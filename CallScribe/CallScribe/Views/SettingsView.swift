import Speech
import SwiftUI

private struct LanguageOption: Identifiable, Hashable {
    let id: String
    let name: String

    static let all: [LanguageOption] = SFSpeechRecognizer.supportedLocales()
        .map { LanguageOption(id: $0.identifier, name: Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
        .sorted { $0.name < $1.name }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(PrefKey.twilioNumber) private var twilioNumber = ""
    @AppStorage(PrefKey.accountSID) private var accountSID = ""
    @AppStorage(PrefKey.apiKeySID) private var apiKeySID = ""
    @State private var twilioSecret = Keychain.get(SecretKey.twilioSecret) ?? ""
    @State private var twilioStatus: String?
    @State private var testingTwilio = false

    @AppStorage(PrefKey.engine) private var engine: TranscriptionEngine = .onDevice
    @AppStorage(PrefKey.language) private var language = ""
    @State private var geminiKey = Keychain.get(SecretKey.geminiKey) ?? ""
    @AppStorage(PrefKey.geminiModel) private var geminiModel = Defaults.geminiModel

    @AppStorage(PrefKey.googleClientID) private var googleClientID = ""
    @AppStorage(PrefKey.googleEmail) private var googleEmail = ""
    @AppStorage(PrefKey.driveFolderName) private var driveFolderName = Defaults.driveFolderName
    @State private var signedIn = Keychain.get(SecretKey.googleRefreshToken) != nil
    @State private var googleStatus: String?
    @State private var signingIn = false

    @AppStorage(PrefKey.deleteFromTwilio) private var deleteFromTwilio = false

    var body: some View {
        NavigationStack {
            Form {
                twilioSection
                transcriptionSection
                driveSection
                Section {
                    Toggle("Delete from Twilio after saving to Drive", isOn: $deleteFromTwilio)
                } footer: {
                    Text("Removes each recording from Twilio once it's safely in your Google Drive.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: twilioSecret) { _, value in
                Keychain.set(value.trimmingCharacters(in: .whitespacesAndNewlines), for: SecretKey.twilioSecret)
            }
            .onChange(of: geminiKey) { _, value in
                Keychain.set(value.trimmingCharacters(in: .whitespacesAndNewlines), for: SecretKey.geminiKey)
            }
            .onChange(of: driveFolderName) { _, _ in
                UserDefaults.standard.removeObject(forKey: PrefKey.driveFolderID)
            }
        }
    }

    // MARK: - Sections

    private var twilioSection: some View {
        Section {
            TextField("Recording line number, e.g. +16125550100", text: $twilioNumber)
                .keyboardType(.phonePad)
            TextField("Account SID (starts with AC)", text: $accountSID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("API key SID (starts with SK, optional)", text: $apiKeySID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField(apiKeySID.isEmpty ? "Auth token" : "API key secret", text: $twilioSecret)
            Button {
                testTwilio()
            } label: {
                HStack {
                    Text("Test Connection")
                    if testingTwilio {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(accountSID.isEmpty || twilioSecret.isEmpty || testingTwilio)
            if let twilioStatus {
                Text(twilioStatus)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Recording line (Twilio)")
        } footer: {
            Text("Your Twilio number answers silently and records the call once you merge it in. The README's setup guide shows how to create it.")
        }
    }

    private var transcriptionSection: some View {
        Section {
            Picker("Transcribe on", selection: $engine) {
                ForEach(TranscriptionEngine.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            if engine == .onDevice {
                Picker("Language", selection: $language) {
                    Text("Same as iPhone").tag("")
                    ForEach(LanguageOption.all) { option in
                        Text(option.name).tag(option.id)
                    }
                }
            } else {
                SecureField("Gemini API key", text: $geminiKey)
                TextField("Model", text: $geminiModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            Text("Transcription")
        } footer: {
            Text(engine == .onDevice
                 ? "Apple's speech recognition runs on your iPhone, so the audio stays on it. It doesn't label who is speaking."
                 : "Gemini labels each speaker and adds a summary and action items. The audio is sent to Google. On Gemini's free tier, Google may use it to improve its products.")
        }
    }

    private var driveSection: some View {
        Section {
            TextField("OAuth client ID (…apps.googleusercontent.com)", text: $googleClientID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if signedIn {
                LabeledContent("Signed in", value: googleEmail.isEmpty ? "Yes" : googleEmail)
                Button("Sign Out", role: .destructive) {
                    GoogleAuth.shared.signOut()
                    signedIn = false
                    googleEmail = ""
                }
            } else {
                Button {
                    signIn()
                } label: {
                    HStack {
                        Text("Sign In with Google")
                        if signingIn {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(googleClientID.trimmingCharacters(in: .whitespaces).isEmpty || signingIn)
            }
            TextField("Folder name", text: $driveFolderName)
            if let googleStatus {
                Text(googleStatus)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Google Drive")
        } footer: {
            Text("Each call is saved to this Drive folder as an MP3 and a Google Doc transcript. CallScribe can only see the files it creates.")
        }
    }

    // MARK: - Actions

    private func testTwilio() {
        testingTwilio = true
        twilioStatus = nil
        Task {
            defer { testingTwilio = false }
            guard let client = TwilioClient(config: AppConfig.load()) else {
                twilioStatus = "Fill in the Account SID and secret first."
                return
            }
            do {
                let count = try await client.recordings().count
                twilioStatus = "✓ Connected. \(count) recording\(count == 1 ? "" : "s") on Twilio."
            } catch {
                twilioStatus = "✗ \(error.localizedDescription)"
            }
        }
    }

    private func signIn() {
        signingIn = true
        googleStatus = nil
        Task {
            defer { signingIn = false }
            do {
                try await GoogleAuth.shared.signIn(clientID: googleClientID)
                signedIn = true
                if let token = try? await GoogleAuth.shared.accessToken(clientID: googleClientID),
                   let email = try? await DriveClient(accessToken: token).userEmail() {
                    googleEmail = email
                }
            } catch {
                googleStatus = error.localizedDescription
            }
        }
    }
}
