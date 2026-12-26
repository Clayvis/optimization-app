import AVKit
import SwiftUI

/// Plays one of the owner's clips (Media/intro.mp4 and the others) full
/// screen, then closes. Used for the intro, the victory and the bounty clips.
struct GrandLineClipPlayer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .padding()
            }
            .accessibilityLabel("Close clip")
        }
        .onAppear {
            guard player == nil else { return }
            let newPlayer = AVPlayer(url: url)
            player = newPlayer
            newPlayer.play()
        }
        // Close when the clip ends.
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            dismiss()
        }
        .onDisappear { player?.pause() }
    }
}

/// Identifies which clip a sheet is showing.
struct GrandLineClip: Identifiable {
    let media: GrandLineMedia
    let url: URL
    var id: String { media.rawValue }
}
