import SwiftUI

struct CallDetailView: View {
    let callID: String

    @Environment(CallLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var confirmDelete = false

    var body: some View {
        if let call = library.record(callID) {
            List {
                Section {
                    TextField("Who was the call with?", text: $label)
                        .textInputAutocapitalization(.words)
                        .onSubmit { library.setLabel(label, for: callID) }
                    LabeledContent("When", value: call.date.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Length", value: call.durationText)
                    LabeledContent("Status") {
                        Text(call.statusText)
                            .foregroundStyle(call.stage == .failed ? Color.red : Color.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    if call.stage == .failed {
                        Button("Try Again") { library.retry(callID) }
                    }
                }

                if library.hasAudio(callID) {
                    Section("Recording") {
                        AudioPlayerView(url: library.audioURL(for: callID))
                    }
                }

                if call.docURL != nil || call.audioDriveURL != nil {
                    Section("Google Drive") {
                        if let url = call.docURL {
                            Link(destination: url) {
                                Label("Open Transcript in Google Docs", systemImage: "doc.richtext")
                            }
                        }
                        if let url = call.audioDriveURL {
                            Link(destination: url) {
                                Label("Open Recording in Google Drive", systemImage: "waveform")
                            }
                        }
                    }
                }

                if let transcript = call.transcript {
                    Section {
                        Text(transcript)
                            .textSelection(.enabled)
                    } header: {
                        HStack {
                            Text("Transcript")
                            Spacer()
                            ShareLink(item: TranscriptDocument.plainText(for: call)) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("Share transcript")
                        }
                    } footer: {
                        if let engine = call.engine {
                            Text("Transcribed by \(engine).")
                        }
                    }
                }
            }
            .navigationTitle(call.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if call.transcript != nil {
                            Button {
                                library.retranscribe(callID)
                            } label: {
                                Label("Transcribe Again", systemImage: "arrow.clockwise")
                            }
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Delete Call", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Delete this call?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        await library.delete(callID)
                        dismiss()
                    }
                }
            } message: {
                Text("This removes the recording from this iPhone and from Twilio. Files already saved to Google Drive stay there.")
            }
            .onAppear { label = call.label }
            .onDisappear {
                if let current = library.record(callID), current.label != label {
                    library.setLabel(label, for: callID)
                }
            }
        } else {
            ContentUnavailableView("Call not found", systemImage: "phone.down")
        }
    }
}
