import SwiftUI
import UIKit

struct RecordCallView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case newCall = "New call"
        case ongoing = "Call in progress"
        var id: String { rawValue }
    }

    @Environment(CallLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrefKey.twilioNumber) private var twilioNumber = ""
    @State private var label = ""
    @State private var mode = Mode.newCall

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Call type", selection: $mode) {
                        ForEach(Mode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Who's the call with? (optional)") {
                    TextField("Name", text: $label)
                        .textInputAutocapitalization(.words)
                }

                Section {
                    Button(action: start) {
                        HStack {
                            Spacer()
                            Label("Connect Recording Line", systemImage: "record.circle.fill")
                                .font(.headline)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                    .foregroundStyle(.white)
                    .listRowBackground(twilioNumber.isEmpty ? Color.gray : Color.red)
                    .disabled(twilioNumber.isEmpty)
                } footer: {
                    if twilioNumber.isEmpty {
                        Text("Add your recording line's number in Settings first.")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.subheadline.bold())
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.accentColor.opacity(0.15)))
                            Text(step)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("How it works")
                } footer: {
                    Text("Your carrier needs to support 3-way calling (most do). After you hang up, open CallScribe and it'll transcribe the call and save it to Google Drive.")
                }
            }
            .navigationTitle("Record a Call")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var steps: [String] {
        switch mode {
        case .newCall:
            return [
                "Tap Connect Recording Line. Your iPhone calls your recording line. You'll hear \"Ready\", then silence.",
                "Tap Add Call and dial the person you want to talk to.",
                "When they answer, tap Merge Calls. Everything is recorded until you hang up.",
            ]
        case .ongoing:
            return [
                "Tap Connect Recording Line. Your current call is put on hold while the line connects, and you'll hear \"Ready\".",
                "Tap Merge Calls. Everything is recorded until you hang up.",
            ]
        }
    }

    private func start() {
        library.noteRecordingStarted(label: label)
        let digits = twilioNumber.filter { "+0123456789".contains($0) }
        if let url = URL(string: "tel:\(digits)") {
            UIApplication.shared.open(url)
        }
        dismiss()
    }
}
