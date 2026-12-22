import AVFoundation
import Photos
import SwiftUI
import UIKit

/// One photo or video, filling the card.
struct CardView: View {
    let asset: PHAsset
    let isTop: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
            if asset.mediaType == .video && isTop {
                VideoLayer(asset: asset)
            }
        }
        .overlay(alignment: .bottomLeading) { infoBadge }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        .task(id: asset.localIdentifier) {
            for await loaded in MediaLoader.images(for: asset, size: GalleryModel.cardImageSize) {
                image = loaded
            }
        }
    }

    private var infoBadge: some View {
        HStack(spacing: 6) {
            if asset.mediaType == .video {
                Image(systemName: "video.fill")
                Text(Self.duration(asset.duration))
            }
            if let date = asset.creationDate {
                Text(date.formatted(date: .abbreviated, time: .omitted))
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.45), in: Capsule())
        .padding(12)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Plays a video on a loop, muted by default, with a sound toggle.
private struct VideoLayer: View {
    let asset: PHAsset
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var muted = true

    var body: some View {
        ZStack {
            if let player {
                PlayerLayerView(player: player)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                muted.toggle()
                if !muted {
                    // Play sound even when the silent switch is on.
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                }
                player?.isMuted = muted
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .padding(12)
        }
        .task {
            guard let item = await MediaLoader.playerItem(for: asset) else { return }
            let player = AVQueuePlayer()
            player.isMuted = muted
            looper = AVPlayerLooper(player: player, templateItem: item)
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
        }
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }
}

/// Small square thumbnail used in the delete pile.
struct ThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if asset.mediaType == .video {
                    Text(CardView.duration(asset.duration))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(4)
                }
            }
            .task(id: asset.localIdentifier) {
                for await loaded in MediaLoader.images(for: asset, size: CGSize(width: 300, height: 300), mode: .aspectFill) {
                    image = loaded
                }
            }
    }
}
