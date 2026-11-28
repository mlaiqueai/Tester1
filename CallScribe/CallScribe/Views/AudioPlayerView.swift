import AVFoundation
import Combine
import SwiftUI

struct AudioPlayerView: View {
    let url: URL

    @State private var player: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var position: TimeInterval = 0
    private let ticker = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Button {
                    toggle()
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                Slider(value: $position, in: 0...max(player?.duration ?? 1, 1), onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing { player?.currentTime = position }
                })
            }
            HStack {
                Text(OnDeviceTranscriber.timestamp(position))
                Spacer()
                Text(OnDeviceTranscriber.timestamp(player?.duration ?? 0))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .onAppear {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
        }
        .onDisappear {
            player?.stop()
            isPlaying = false
        }
        .onReceive(ticker) { _ in
            guard let player, isPlaying else { return }
            if !isScrubbing { position = player.currentTime }
            if !player.isPlaying { isPlaying = false }
        }
    }

    private func toggle() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isPlaying = true
        }
    }
}
