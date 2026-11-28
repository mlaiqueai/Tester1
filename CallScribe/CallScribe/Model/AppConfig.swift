import Foundation

/// UserDefaults keys (non-secret settings).
enum PrefKey {
    static let twilioNumber = "twilio.number"
    static let accountSID = "twilio.accountSID"
    static let apiKeySID = "twilio.apiKeySID"
    static let engine = "transcription.engine"
    static let language = "transcription.language"
    static let geminiModel = "gemini.model"
    static let googleClientID = "google.clientID"
    static let googleEmail = "google.email"
    static let driveFolderName = "drive.folderName"
    static let driveFolderID = "drive.folderID"
    static let deleteFromTwilio = "behavior.deleteFromTwilio"
    static let pendingLabel = "record.pendingLabel"
}

/// Keychain keys (secrets).
enum SecretKey {
    static let twilioSecret = "twilio.secret"
    static let geminiKey = "gemini.apiKey"
    static let googleRefreshToken = "google.refreshToken"
}

enum Defaults {
    static let driveFolderName = "Call Recordings"
    static let geminiModel = "gemini-flash-latest"
}

enum TranscriptionEngine: String, CaseIterable, Identifiable {
    case onDevice
    case gemini

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onDevice: return "This iPhone"
        case .gemini: return "Gemini"
        }
    }
}

/// A snapshot of every setting the pipeline needs.
struct AppConfig {
    var twilioNumber: String
    var accountSID: String
    var apiKeySID: String
    var twilioSecret: String
    var engine: TranscriptionEngine
    var language: String
    var geminiKey: String
    var geminiModel: String
    var googleClientID: String
    var driveFolderName: String
    var deleteFromTwilio: Bool

    static func load() -> AppConfig {
        let defaults = UserDefaults.standard
        func text(_ key: String, _ fallback: String = "") -> String {
            let value = (defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? fallback : value
        }
        func secret(_ key: String) -> String {
            (Keychain.get(key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return AppConfig(
            twilioNumber: text(PrefKey.twilioNumber),
            accountSID: text(PrefKey.accountSID),
            apiKeySID: text(PrefKey.apiKeySID),
            twilioSecret: secret(SecretKey.twilioSecret),
            engine: TranscriptionEngine(rawValue: text(PrefKey.engine)) ?? .onDevice,
            language: text(PrefKey.language),
            geminiKey: secret(SecretKey.geminiKey),
            geminiModel: text(PrefKey.geminiModel, Defaults.geminiModel),
            googleClientID: text(PrefKey.googleClientID),
            driveFolderName: text(PrefKey.driveFolderName, Defaults.driveFolderName),
            deleteFromTwilio: defaults.object(forKey: PrefKey.deleteFromTwilio) as? Bool ?? false
        )
    }

    var twilioReady: Bool { !accountSID.isEmpty && !twilioSecret.isEmpty }
    var googleReady: Bool { !googleClientID.isEmpty }
}
