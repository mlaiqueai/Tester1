import SwiftUI

struct ContentView: View {
    @Environment(CallLibrary.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PrefKey.twilioNumber) private var twilioNumber = ""
    @State private var showRecord = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Calls")
                .navigationDestination(for: String.self) { id in
                    CallDetailView(callID: id)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                .safeAreaInset(edge: .bottom) { recordBar }
        }
        .sheet(isPresented: $showRecord) {
            RecordCallView()
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            Task { await library.refresh() }
        }) {
            SettingsView()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { library.appBecameActive() }
        }
        .task(id: scenePhase) {
            // While the app is open, check for new recordings every 15 seconds.
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await library.refresh()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if library.calls.isEmpty {
            ContentUnavailableView {
                Label("No recorded calls yet", systemImage: "waveform.circle")
            } description: {
                Text(twilioNumber.isEmpty
                     ? "Set up your recording line in Settings, then tap Record a Call."
                     : "Tap Record a Call to record your next phone call. Transcripts are saved to Google Drive.")
            } actions: {
                if twilioNumber.isEmpty {
                    Button("Open Settings") { showSettings = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else {
            List {
                if let banner = library.banner {
                    Label(banner, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if library.isProcessing {
                    Label("Keep CallScribe open until it finishes transcribing.", systemImage: "hourglass")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(library.calls) { call in
                    NavigationLink(value: call.id) {
                        CallRow(call: call)
                    }
                }
            }
            .refreshable { await library.refresh() }
        }
    }

    private var recordBar: some View {
        Button {
            showRecord = true
        } label: {
            Label("Record a Call", systemImage: "record.circle")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct CallRow: View {
    let call: CallRecord

    var body: some View {
        HStack(spacing: 12) {
            StatusIcon(call: call)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(call.title)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(call.date.formatted(date: .abbreviated, time: .shortened)) · \(call.durationText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(call.statusText)
                    .font(.caption)
                    .foregroundStyle(call.stage == .failed ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

struct StatusIcon: View {
    let call: CallRecord

    var body: some View {
        Group {
            switch call.stage {
            case .inProgress:
                Image(systemName: "record.circle")
                    .foregroundStyle(Color.red)
                    .symbolEffect(.pulse)
            case .waiting:
                Image(systemName: "clock")
                    .foregroundStyle(Color.secondary)
            case .downloading, .transcribing, .uploading:
                ProgressView()
            case .done:
                Image(systemName: call.driveDocID != nil ? "checkmark.icloud.fill" : "doc.text.fill")
                    .foregroundStyle(call.driveDocID != nil ? Color.green : Color.blue)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
            }
        }
        .font(.title3)
    }
}
