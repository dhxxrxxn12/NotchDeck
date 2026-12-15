import NotchDeckCore
import SwiftUI

/// Lock-screen-style Now Playing presentation (from the reference video):
/// giant clock + date, huge artwork (or the current lyric line, huge, with
/// the next line as a small chip) over a blurred-artwork ambient backdrop,
/// and a floating glass player card with controls + favorite.
struct NowPlayingOverlayView: View {
    @Bindable var media: MediaManager
    var onClose: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            backdrop
            content
        }
        .onKeyPress(.escape) { onClose(); return .handled }
    }

    // MARK: - Backdrop

    @ViewBuilder
    private var backdrop: some View {
        if let artwork = media.artwork {
            // Fixed frame + clip: a square image scaledToFill would
            // otherwise inflate the ZStack beyond the window and push
            // the clock/player card off-screen top and bottom.
            GeometryReader { geo in
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 60)
                    .saturation(1.5)
                    .brightness(-0.28)
                    .clipped()
            }
            .ignoresSafeArea()
        } else {
            LinearGradient(colors: [Color(white: 0.10), Color.black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    // MARK: - Content

    private var content: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 54)
            clockView
            Spacer()
            centerStage
            Spacer()
            if media.track != nil {
                playerCard
                    .padding(.bottom, 42)
            }
        }
    }

    private var clockView: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 2) {
                Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 88, weight: .light))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        }
    }

    @ViewBuilder
    private var centerStage: some View {
        if let track = media.track {
            let (currentLine, nextLine) = media.lyrics.currentAndNext(
                at: media.displayPosition,
                duration: track.duration ?? 0
            )
            if let currentLine, !currentLine.isEmpty {
                // Karaoke line: huge current line, next as a small chip.
                VStack(spacing: 14) {
                    Text(currentLine)
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 4)
                        .animation(reduceMotion ? .none : .easeInOut(duration: 0.4),
                                   value: currentLine)
                    if let nextLine, !nextLine.isEmpty {
                        Text(nextLine)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 60)
            } else if let artwork = media.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 300, height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: (media.artworkTint ?? .black).opacity(0.55), radius: 36, y: 14)
            }
        }
    }

    // MARK: - Player card

    private var playerCard: some View {
        let track = media.track
        let duration = max(track?.duration ?? 0, 1)
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                Group {
                    if let artwork = media.artwork {
                        Image(nsImage: artwork).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.12)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.8)))
                    }
                }
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 1) {
                    Text(track?.title ?? "")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track?.artist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                if track != nil {
                    Button { media.toggleFavorite() } label: {
                        Image(systemName: (track?.isFavorite ?? false) ? "heart.fill" : "heart")
                            .foregroundStyle((track?.isFavorite ?? false) ? Color.red : Color.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Favorite")
                }
                Image(systemName: "airplayvideo")
                    .foregroundStyle(Color.white.opacity(0.7))
                    .font(.system(size: 13))
            }

            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { min(media.displayPosition, duration) },
                            set: { media.scrubPosition = $0; media.isScrubbing = true }
                        ),
                        in: 0...duration,
                        onEditingChanged: { editing in
                            if !editing {
                                if let target = media.scrubPosition { media.seek(to: target) }
                                media.scrubPosition = nil
                                media.isScrubbing = false
                            }
                        }
                    )
                    .controlSize(.mini)
                    .tint(.white)
                    HStack {
                        Text(Self.formatTime(media.displayPosition))
                        Spacer()
                        Text("-" + Self.formatTime(max(0, duration - media.displayPosition)))
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                }
            }

            HStack(spacing: 26) {
                Button { media.previousTrack() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 15))
                }
                Button { media.togglePlayPause() } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white))
                        .foregroundStyle(.black)
                }
                Button { media.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 15))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
        .padding(16)
        .frame(width: 430)
        .notchGlass(cornerRadius: 22, interactive: true, tint: media.artworkTint, enabled: true)
        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
    }

    private static func formatTime(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}
