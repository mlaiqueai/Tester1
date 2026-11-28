import AVFoundation
import Foundation
import Speech

enum TranscriptionError: LocalizedError {
    case notAuthorized
    case languageUnsupported(String)
    case recognizerUnavailable
    case unreadableAudio

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Speech recognition is off for CallScribe. Turn it on in the iPhone Settings app under Apps › CallScribe."
        case .languageUnsupported(let id):
            return "Speech recognition doesn't support \(id). Pick another language in CallScribe's settings."
        case .recognizerUnavailable:
            return "Speech recognition isn't available right now. Check your connection, or turn on Dictation in Settings › General › Keyboard."
        case .unreadableAudio:
            return "The recording couldn't be read."
        }
    }
}

/// Transcribes a recording with Apple's Speech framework, on the iPhone when the
/// language supports it. Long calls are split into ~50-second pieces, each cut at
/// the quietest moment so words aren't chopped in half.
enum OnDeviceTranscriber {
    private static let maxChunkSeconds = 55.0
    private static let earliestCutSeconds = 40.0

    static func transcribe(
        fileURL: URL,
        languageID: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        try await ensureAuthorized()
        let locale = languageID.isEmpty ? Locale.current : Locale(identifier: languageID)
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw TranscriptionError.languageUnsupported(locale.identifier)
        }
        guard recognizer.isAvailable else { throw TranscriptionError.recognizerUnavailable }

        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: fileURL)
        } catch {
            throw TranscriptionError.unreadableAudio
        }
        let format = source.processingFormat
        let rate = format.sampleRate
        let totalFrames = source.length
        guard totalFrames > 0, rate > 0 else { return "" }

        let maxFrames = AVAudioFrameCount(rate * maxChunkSeconds)
        let earliestCut = Int(rate * earliestCutSeconds)
        let window = max(1, Int(rate / 10))
        var position: AVAudioFramePosition = 0
        var paragraphs: [String] = []

        while position < totalFrames {
            try Task.checkCancellation()
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxFrames) else {
                throw TranscriptionError.unreadableAudio
            }
            do {
                source.framePosition = position
                try source.read(into: buffer, frameCount: maxFrames)
            } catch {
                if position == 0 { throw TranscriptionError.unreadableAudio }
                break   // MP3 lengths are estimates; reading past the real end fails.
            }
            if buffer.frameLength == 0 { break }

            let reachedEnd = position + AVAudioFramePosition(buffer.frameLength) >= totalFrames
            if !reachedEnd {
                buffer.frameLength = quietestCut(in: buffer, notBefore: earliestCut, window: window)
            }

            let text = try await recognize(buffer, recognizer: recognizer)
            if !text.isEmpty {
                paragraphs.append("[\(timestamp(Double(position) / rate))] \(text)")
            }
            position += AVAudioFramePosition(buffer.frameLength)
            progress(min(1, Double(position) / Double(totalFrames)))
        }
        return paragraphs.joined(separator: "\n\n")
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%02d:%02d", minutes, secs)
    }

    // MARK: - Private

    private static func ensureAuthorized() async throws {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard status == .authorized else { throw TranscriptionError.notAuthorized }
    }

    /// Picks the quietest 0.1 s window after `notBefore` and returns the frame count to keep.
    private static func quietestCut(in buffer: AVAudioPCMBuffer, notBefore earliest: Int, window: Int) -> AVAudioFrameCount {
        let length = Int(buffer.frameLength)
        guard let samples = buffer.floatChannelData?[0], length > earliest + window else {
            return buffer.frameLength
        }
        var bestStart = length - window
        var bestEnergy = Float.greatestFiniteMagnitude
        var start = earliest
        while start + window <= length {
            var energy: Float = 0
            for index in start..<(start + window) {
                energy += samples[index] * samples[index]
            }
            if energy < bestEnergy {
                bestEnergy = energy
                bestStart = start
            }
            start += window
        }
        return AVAudioFrameCount(bestStart + window / 2)
    }

    private static func recognize(_ buffer: AVAudioPCMBuffer, recognizer: SFSpeechRecognizer) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeWAV(buffer, to: url)

        if recognizer.supportsOnDeviceRecognition {
            do {
                return try await recognize(url: url, recognizer: recognizer, onDevice: true)
            } catch {
                // On-device models can be missing or busy; fall back to Apple's servers.
            }
        }
        return try await recognize(url: url, recognizer: recognizer, onDevice: false)
    }

    private static func recognize(url: URL, recognizer: SFSpeechRecognizer, onDevice: Bool) async throws -> String {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = onDevice

        return try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeGate()
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    if gate.claim() {
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    }
                } else if let error {
                    guard gate.claim() else { return }
                    if isNoSpeech(error) {
                        continuation.resume(returning: "")
                    } else {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private static func isNoSpeech(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == "kAFAssistantErrorDomain" && [203, 1110].contains(nsError.code)
    }

    private static func writeWAV(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let format = buffer.format
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        try file.write(from: buffer)
        // The file is closed when `file` goes out of scope here.
    }
}
