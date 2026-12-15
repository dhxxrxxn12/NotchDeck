import AppKit
import NotchDeckCore
import SwiftUI

/// Home tab: Now Playing (left) + next-event calendar strip (right).
/// Fits the 640x180 expanded panel under the notch band.
struct HomeView: View {
    @Bindable var media: MediaManager
    @Bindable var calendar: CalendarService
    var liquidGlassEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            playerSection
            Divider().overlay(Color.white.opacity(0.14))
            calendarStrip
                .frame(width: 196)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Player

    private var playerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            playerRow
            if let denied = media.deniedSource {
                deniedRow(for: denied)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Single-line Automation-denied message, full width below the player
    /// (never squeezed beside the visualizer).
    private func deniedRow(for denied: MediaAppID) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 10))
            Text("\(denied.rawValue) automation denied — enable NotchDeck in System Settings → Privacy → Automation")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button("Open Settings") { media.openAutomationSettings() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
    }

    private var playerRow: some View {
        HStack(spacing: 14) {
            artworkView
            VStack(alignment: .leading, spacing: 6) {
                if let track = media.track {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    progressSection(for: track)
                    controlsRow
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No music playing")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Play something in Apple Music or Spotify")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
            }
            AudioBarsView(isPlaying: media.isPlaying, reduceMotion: reduceMotion)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var artworkView: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Group {
            if let artwork = media.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
            } else {
                shape.fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.10)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.white.opacity(0.75))
                    )
            }
        }
        .frame(width: media.deniedSource == nil ? 72 : 54, height: media.deniedSource == nil ? 72 : 54)
        .clipShape(shape)
        .shadow(color: (media.artworkTint ?? Color.black).opacity(media.artwork != nil ? 0.55 : 0.35),
                radius: 10, y: 4)
    }

    private func progressSection(for track: TrackInfo) -> some View {
        let duration = max(track.duration ?? 0, 1)
        return TimelineView(.periodic(from: .now, by: 0.5)) { _ in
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
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.55))
            }
        }
    }

    @ViewBuilder
    private var playButton: some View {
        if liquidGlassEnabled, #available(macOS 26, *) {
            Button { media.togglePlayPause() } label: {
                Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(media.artworkTint ?? Color.accentColor).interactive(true), in: Circle())
        } else {
            Button { media.togglePlayPause() } label: {
                Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 20) {
            Button { media.previousTrack() } label: {
                Image(systemName: "backward.fill").font(.system(size: 12))
                    .frame(width: 28, height: 28)
            }
            .notchGlass(cornerRadius: 14, interactive: true, enabled: liquidGlassEnabled)
            playButton
            Button { media.nextTrack() } label: {
                Image(systemName: "forward.fill").font(.system(size: 12))
                    .frame(width: 28, height: 28)
            }
            .notchGlass(cornerRadius: 14, interactive: true, enabled: liquidGlassEnabled)
            Spacer()
            // Heart: native favorite on Apple Music, local store on Spotify.
            Button { media.toggleFavorite() } label: {
                Image(systemName: (media.track?.isFavorite ?? false) ? "heart.fill" : "heart")
                    .font(.system(size: 13))
                    .foregroundStyle((media.track?.isFavorite ?? false) ? Color.red : Color.white.opacity(0.8))
                    .frame(width: 28, height: 28)
            }
            .notchGlass(cornerRadius: 14, interactive: true, enabled: liquidGlassEnabled)
            .help(media.track?.source == .appleMusic ? "Favorite (Apple Music)" : "Favorite (stored locally)")
            // Output device (bottom-right of the player).
            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Image(systemName: "airplayvideo")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 28, height: 28)
            }
            .notchGlass(cornerRadius: 14, interactive: true,
                        tint: media.artworkTint, enabled: liquidGlassEnabled)
            .help("Output device / Sound settings")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    // MARK: - Calendar strip

    @ViewBuilder
    private var calendarStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Next Event", systemImage: "calendar")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .textCase(.uppercase)

            switch calendar.permission {
            case .granted:
                if let event = calendar.nextEvent {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(event.color)
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Text(Self.eventTimeText(event))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.6))
                            if let location = event.location, !location.isEmpty {
                                Text(location)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                    .lineLimit(1)
                            }
                            Text(Self.relativeText(for: event.startDate))
                                .font(.system(size: 10))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("No upcoming events")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.7))
                    }
                }
            case .unknown:
                Text("See your next event here")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.6))
                Button("Allow Calendar Access") {
                    Task { await calendar.requestAccess() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case .denied:
                Text("Calendar access denied. Enable NotchDeck in System Settings → Privacy → Calendars.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .notchGlass(cornerRadius: 12, enabled: liquidGlassEnabled)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Formatting

    static func formatTime(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    static func eventTimeText(_ event: NextEventInfo) -> String {
        let day: String
        if Calendar.current.isDateInToday(event.startDate) {
            day = "Today"
        } else if Calendar.current.isDateInTomorrow(event.startDate) {
            day = "Tomorrow"
        } else {
            day = DateFormatter().then { f in f.dateFormat = "EEE"; return f.string(from: event.startDate) }
        }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return "\(day) \(f.string(from: event.startDate))–\(f.string(from: event.endDate))"
    }

    static func relativeText(for date: Date) -> String {
        let diff = date.timeIntervalSinceNow
        if diff <= 0 { return "happening now" }
        if diff < 3600 { return "in \(max(1, Int(diff / 60)))m" }
        if diff < 86400 { return "in \(Int(diff / 3600))h" }
        return "in \(Int(diff / 86400))d"
    }
}

private extension DateFormatter {
    func then(_ block: (DateFormatter) -> String) -> String { block(self) }
}
