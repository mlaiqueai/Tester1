import Foundation
import Observation
import UIKit

private struct PendingLabel: Codable {
    var text: String
    var date: Date
}

enum PipelineError: LocalizedError {
    case twilioNotSetUp
    case geminiNotSetUp
    case audioGone

    var errorDescription: String? {
        switch self {
        case .twilioNotSetUp:
            return "Add your Twilio details in Settings."
        case .geminiNotSetUp:
            return "Add a Gemini API key in Settings, or switch transcription to This iPhone."
        case .audioGone:
            return "The recording is no longer on this iPhone or on Twilio."
        }
    }
}

/// Owns the list of calls and runs each one through
/// Twilio download → transcription → Google Drive upload → (optional) Twilio cleanup.
@MainActor
@Observable
final class CallLibrary {
    static let shared = CallLibrary()

    private(set) var calls: [CallRecord] = []
    private(set) var isProcessing = false
    var banner: String?

    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var hidden: Set<String> = []
    @ObservationIgnored private var processingTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private init() {
        load()
    }

    // MARK: - Lookup

    func record(_ id: String) -> CallRecord? {
        calls.first { $0.id == id }
    }

    func audioURL(for id: String) -> URL {
        Self.audioDirectory.appendingPathComponent("\(id).mp3")
    }

    func hasAudio(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: audioURL(for: id).path)
    }

    // MARK: - Recording line

    /// Remembers who the next recording is with, so it can be labelled when it shows up.
    func noteRecordingStarted(label: String) {
        let pending = PendingLabel(text: label.trimmingCharacters(in: .whitespacesAndNewlines), date: Date())
        if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: PrefKey.pendingLabel)
        }
    }

    private func takePendingLabel(near date: Date) -> String? {
        guard let data = UserDefaults.standard.data(forKey: PrefKey.pendingLabel),
              let pending = try? JSONDecoder().decode(PendingLabel.self, from: data) else { return nil }
        let gap = date.timeIntervalSince(pending.date)
        guard gap > -120, gap < 30 * 60 else { return nil }
        UserDefaults.standard.removeObject(forKey: PrefKey.pendingLabel)
        return pending.text.isEmpty ? nil : pending.text
    }

    // MARK: - Syncing

    /// Gives calls that failed (often because the app was in the background) another try.
    func appBecameActive() {
        var changed = false
        for index in calls.indices where calls[index].stage == .failed && calls[index].attempts < 3 {
            calls[index].stage = .waiting
            changed = true
        }
        if changed { save() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        let config = AppConfig.load()
        if let twilio = TwilioClient(config: config) {
            isRefreshing = true
            do {
                let recordings = try await twilio.recordings()
                merge(recordings)
                banner = nil
            } catch {
                banner = "Couldn't check Twilio for new recordings: \(error.localizedDescription)"
            }
            isRefreshing = false
        }
        startProcessing()
    }

    private func merge(_ recordings: [TwilioRecording]) {
        var changed = false
        for recording in recordings where !hidden.contains(recording.sid) {
            let state = recording.state
            if let index = calls.firstIndex(where: { $0.id == recording.sid }) {
                if calls[index].stage == .inProgress && state == .ready {
                    calls[index].stage = .waiting
                    calls[index].duration = recording.seconds
                    changed = true
                }
                continue
            }
            guard state != .unusable else { continue }
            let date = recording.date ?? Date()
            var call = CallRecord(
                id: recording.sid,
                date: date,
                duration: recording.seconds,
                stage: state == .ready ? .waiting : .inProgress
            )
            if let label = takePendingLabel(near: date) { call.label = label }
            calls.append(call)
            changed = true
        }
        if changed {
            calls.sort { $0.date > $1.date }
            save()
        }
    }

    // MARK: - Processing

    func startProcessing() {
        guard processingTask == nil, nextJob(handled: []) != nil else { return }
        processingTask = Task {
            await self.runQueue()
            self.processingTask = nil
        }
    }

    private func nextJob(handled: Set<String>) -> String? {
        let config = AppConfig.load()
        let canUpload = config.googleReady && GoogleAuth.shared.isSignedIn
        return calls.first {
            !handled.contains($0.id) && $0.needsWork(canUpload: canUpload, deleteFromTwilio: config.deleteFromTwilio)
        }?.id
    }

    private func runQueue() async {
        isProcessing = true
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "Transcribe calls") {
            MainActor.assumeIsolated { CallLibrary.shared.endBackgroundTask() }
        }
        var handled: Set<String> = []
        while let id = nextJob(handled: handled) {
            handled.insert(id)
            await process(id, config: AppConfig.load())
        }
        endBackgroundTask()
        isProcessing = false
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func process(_ id: String, config: AppConfig) async {
        do {
            try await runSteps(id, config: config)
            update(id) {
                $0.stage = .done
                $0.progress = nil
                $0.error = nil
                $0.attempts = 0
            }
        } catch is CancellationError {
            update(id) {
                $0.stage = .waiting
                $0.progress = nil
            }
        } catch {
            update(id) {
                $0.stage = .failed
                $0.progress = nil
                $0.error = error.localizedDescription
                $0.attempts += 1
            }
        }
        save()
    }

    private func runSteps(_ id: String, config: AppConfig) async throws {
        guard var call = record(id) else { return }
        let twilio = TwilioClient(config: config)
        let localAudio = audioURL(for: id)

        // 1. Copy the recording from Twilio to the phone.
        if !hasAudio(id) && !call.deletedFromTwilio {
            guard let twilio else { throw PipelineError.twilioNotSetUp }
            update(id) {
                $0.stage = .downloading
                $0.progress = nil
            }
            try FileManager.default.createDirectory(at: Self.audioDirectory, withIntermediateDirectories: true)
            try await twilio.download(id, to: localAudio)
        }

        // 2. Transcribe.
        if call.transcript == nil {
            guard hasAudio(id) else { throw PipelineError.audioGone }
            update(id) {
                $0.stage = .transcribing
                $0.progress = config.engine == .onDevice ? 0 : nil
            }
            let text: String
            let engineName: String
            switch config.engine {
            case .onDevice:
                text = try await OnDeviceTranscriber.transcribe(fileURL: localAudio, languageID: config.language) { fraction in
                    Task { @MainActor in
                        CallLibrary.shared.update(id) { $0.progress = fraction }
                    }
                }
                engineName = "Apple speech recognition"
            case .gemini:
                guard !config.geminiKey.isEmpty else { throw PipelineError.geminiNotSetUp }
                text = try await GeminiTranscriber(apiKey: config.geminiKey, model: config.geminiModel)
                    .transcribe(audioURL: localAudio, context: call.label)
                engineName = "Gemini (\(config.geminiModel))"
            }
            let transcript = text.isEmpty ? "(No speech was detected in this recording.)" : text
            update(id) {
                $0.transcript = transcript
                $0.engine = engineName
            }
            save()
        }
        call = record(id) ?? call

        // 3. Save the audio and a Google Doc transcript to Drive.
        if config.googleReady && GoogleAuth.shared.isSignedIn && call.driveDocID == nil {
            update(id) {
                $0.stage = .uploading
                $0.progress = nil
            }
            let token = try await GoogleAuth.shared.accessToken(clientID: config.googleClientID)
            let drive = DriveClient(accessToken: token)
            let folderID = try await drive.folderID(
                named: config.driveFolderName,
                cachedID: UserDefaults.standard.string(forKey: PrefKey.driveFolderID)
            )
            UserDefaults.standard.set(folderID, forKey: PrefKey.driveFolderID)
            let baseName = TranscriptDocument.baseName(for: call)

            if call.driveAudioID == nil && hasAudio(id) {
                let audioID = try await drive.upload(
                    Data(contentsOf: localAudio),
                    name: "\(baseName).mp3",
                    contentType: "audio/mpeg",
                    convertTo: nil,
                    folderID: folderID
                )
                update(id) { $0.driveAudioID = audioID }
                save()
            }
            call = record(id) ?? call

            let docID = try await drive.upload(
                Data(TranscriptDocument.html(for: call).utf8),
                name: "\(baseName) – Transcript",
                contentType: "text/html",
                convertTo: DriveClient.docMimeType,
                folderID: folderID
            )
            update(id) { $0.driveDocID = docID }
            save()
        }
        call = record(id) ?? call

        // 4. Remove the recording from Twilio once it's safely in Drive.
        if config.deleteFromTwilio && call.driveDocID != nil && !call.deletedFromTwilio, let twilio {
            try await twilio.delete(id)
            update(id) { $0.deletedFromTwilio = true }
        }
    }

    // MARK: - User actions

    func retry(_ id: String) {
        update(id) {
            $0.stage = .waiting
            $0.error = nil
            $0.attempts = 0
        }
        save()
        startProcessing()
    }

    func retranscribe(_ id: String) {
        update(id) {
            $0.transcript = nil
            $0.engine = nil
            $0.driveDocID = nil
            $0.stage = .waiting
            $0.error = nil
            $0.attempts = 0
        }
        save()
        startProcessing()
    }

    func setLabel(_ label: String, for id: String) {
        update(id) { $0.label = label.trimmingCharacters(in: .whitespacesAndNewlines) }
        save()
    }

    func delete(_ id: String) async {
        if let call = record(id), !call.deletedFromTwilio, let twilio = TwilioClient(config: AppConfig.load()) {
            try? await twilio.delete(id)
        }
        try? FileManager.default.removeItem(at: audioURL(for: id))
        hidden.insert(id)
        calls.removeAll { $0.id == id }
        save()
    }

    // MARK: - Storage

    fileprivate func update(_ id: String, _ change: (inout CallRecord) -> Void) {
        guard let index = calls.firstIndex(where: { $0.id == id }) else { return }
        change(&calls[index])
    }

    private static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CallScribe", isDirectory: true)
    }

    static var audioDirectory: URL {
        supportDirectory.appendingPathComponent("Audio", isDirectory: true)
    }

    private static var callsFile: URL { supportDirectory.appendingPathComponent("calls.json") }
    private static var hiddenFile: URL { supportDirectory.appendingPathComponent("hidden.json") }

    private func load() {
        if let data = try? Data(contentsOf: Self.callsFile),
           let saved = try? JSONDecoder().decode([CallRecord].self, from: data) {
            calls = saved.map { call in
                var call = call
                if call.isBusy {
                    call.stage = .waiting
                    call.progress = nil
                }
                return call
            }
        }
        if let data = try? Data(contentsOf: Self.hiddenFile),
           let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            hidden = saved
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: Self.supportDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(calls).write(to: Self.callsFile, options: .atomic)
            try JSONEncoder().encode(hidden).write(to: Self.hiddenFile, options: .atomic)
        } catch {
            banner = "Couldn't save your call list: \(error.localizedDescription)"
        }
    }
}
