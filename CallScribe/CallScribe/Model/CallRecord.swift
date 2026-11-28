import Foundation

/// One recorded call, keyed by its Twilio recording SID.
struct CallRecord: Codable, Identifiable, Hashable {
    enum Stage: String, Codable {
        case inProgress     // Twilio is still recording or processing
        case waiting        // ready to download / transcribe / upload
        case downloading
        case transcribing
        case uploading
        case done
        case failed
    }

    let id: String
    var date: Date
    var duration: Int
    var label: String = ""
    var stage: Stage
    var progress: Double?
    var error: String?
    var attempts: Int = 0
    var transcript: String?
    var engine: String?
    var driveAudioID: String?
    var driveDocID: String?
    var deletedFromTwilio = false

    var title: String { label.isEmpty ? "Call" : label }

    var durationText: String {
        let minutes = duration / 60
        let seconds = duration % 60
        if minutes >= 60 { return "\(minutes / 60) h \(minutes % 60) min" }
        if minutes > 0 { return "\(minutes) min \(seconds) s" }
        return "\(seconds) s"
    }

    var isBusy: Bool {
        stage == .downloading || stage == .transcribing || stage == .uploading
    }

    var hasSpeakerLabels: Bool { engine?.hasPrefix("Gemini") ?? false }

    var statusText: String {
        switch stage {
        case .inProgress:
            return "Recording…"
        case .waiting:
            return "Waiting to transcribe"
        case .downloading:
            return "Downloading recording…"
        case .transcribing:
            if let progress { return "Transcribing… \(Int(progress * 100))%" }
            return "Transcribing…"
        case .uploading:
            return "Saving to Google Drive…"
        case .done:
            if driveDocID != nil { return "Saved to Google Drive" }
            return "Transcribed (sign in to Google in Settings to save to Drive)"
        case .failed:
            return "Failed: \(error ?? "unknown error")"
        }
    }

    var docURL: URL? {
        driveDocID.flatMap { URL(string: "https://docs.google.com/document/d/\($0)/edit") }
    }

    var audioDriveURL: URL? {
        driveAudioID.flatMap { URL(string: "https://drive.google.com/file/d/\($0)/view") }
    }

    /// Whether the pipeline still has something to do for this call.
    func needsWork(canUpload: Bool, deleteFromTwilio: Bool) -> Bool {
        guard stage == .waiting || stage == .done else { return false }
        if transcript == nil { return true }
        if canUpload && driveDocID == nil { return true }
        if deleteFromTwilio && driveDocID != nil && !deletedFromTwilio { return true }
        return stage != .done
    }
}
