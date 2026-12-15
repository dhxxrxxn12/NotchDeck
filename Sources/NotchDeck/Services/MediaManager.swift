import AppKit
import Foundation
import NotchDeckCore
import Observation
import SwiftUI

/// Owns now-playing state for Home.
///
/// Data flow:
///  - Distributed notifications (Music playerInfo / Spotify PlaybackStateChanged)
///    push track changes instantly (parsed by the pure Core parsers).
///  - AppleScript fetches refine state and provide position; the first fetch
///    against a running player lazily triggers the Automation prompt.
///  - Position polling (1s, full fetch every 5s) runs ONLY while music is
///    playing or the panel is expanded — otherwise the task is cancelled
///    and idle CPU stays ~0.
///  - Playing state drives `viewModel.hasLiveActivity` (live pill), which
///    the panel prioritises as recording > timer > music in later phases.
@MainActor
@Observable
final class MediaManager {
    // MARK: Observable state (read by HomeView / live pill)

    var track: TrackInfo?
    var artwork: NSImage?
    var artworkTint: Color?
    /// Parsed lyrics for the current track (empty when unavailable).
    var lyrics = LyricsTrack(lines: [])
    private var lyricsKey: String?
    /// Source app whose Automation permission was denied (inline UI).
    var deniedSource: MediaAppID? {
        didSet { onDeniedChange?() }
    }

    /// Set by the app layer: panel height grows to fit the denied row.
    var onDeniedChange: (() -> Void)?
    /// Scrub state while the user drags the progress slider.
    var scrubPosition: Double?
    var isScrubbing = false

    /// Set by the app layer: live-activity priority (timer > music) is
    /// computed centrally there, not here.
    var onPlayingChange: ((Bool) -> Void)?

    var isPlaying: Bool { track?.isPlaying == true }

    /// Position to display right now: scrub value while scrubbing,
    /// otherwise last polled position extrapolated by elapsed time.
    var displayPosition: TimeInterval {
        if isScrubbing, let scrubPosition { return scrubPosition }
        guard let track, let base = track.position else { return 0 }
        var pos = base
        if track.isPlaying {
            pos += Date().timeIntervalSince(positionTimestamp)
        }
        if let duration = track.duration {
            pos = min(max(pos, 0), duration)
        }
        return pos
    }

    // MARK: Dependencies / private state

    private let viewModel: NotchViewModel
    private let providers: [MediaProvider]
    private var activeSource: MediaAppID?
    // NOTE: no session blacklist for denied providers — after the user
    // grants Automation in Settings, fetches must recover immediately
    // without an app restart (that was the reported dead-controls bug).
    private var positionTimestamp = Date()
    private var artworkKey: String?
    private var pollingTask: Task<Void, Never>?
    private var observerTokens: [NSObjectProtocol] = []
    private var panelExpanded = false
    private let isDemoMode: Bool

    init(viewModel: NotchViewModel) {
        self.viewModel = viewModel
        self.providers = [AppleMusicProvider(), SpotifyProvider()]
        self.isDemoMode = ProcessInfo.processInfo.environment["NOTCHDECK_DEMO_TRACK"] != nil
        if isDemoMode { setUpDemoTrack() }
        observePanelState()
    }

    /// Called from AppDelegate.applicationWillTerminate (deinit of a
    /// @MainActor class is nonisolated and cannot touch this state).
    func tearDown() {
        pollingTask?.cancel()
        pollingTask = nil
        for token in observerTokens {
            DistributedNotificationCenter.default().removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens = []
    }

    // MARK: - Lifecycle

    func start() {
        // Distributed notifications (instant track-change pushes).
        let dnc = DistributedNotificationCenter.default()
        observerTokens.append(dnc.addObserver(forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.handleMusicNotification(note) }
        })
        observerTokens.append(dnc.addObserver(forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.handleSpotifyNotification(note) }
        })
        // App launch/termination: first detection of a running player is
        // what lazily triggers the Automation prompt (via fetchState).
        let workspace = NSWorkspace.shared.notificationCenter
        observerTokens.append(workspace.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bid = app.bundleIdentifier,
                      bid == "com.apple.Music" || bid == "com.spotify.client" else { return }
                await self.refreshFull()
            }
        })
        observerTokens.append(workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bid = app.bundleIdentifier,
                      bid == "com.apple.Music" || bid == "com.spotify.client" else { return }
                if let stopped = self.track, stopped.source.rawValue == (bid == "com.apple.Music" ? MediaAppID.appleMusic.rawValue : MediaAppID.spotify.rawValue) {
                    self.apply(nil, source: stopped.source)
                }
            }
        })
        Task { await refreshFull() }
    }

    // MARK: - Notification handlers

    private func handleMusicNotification(_ note: Notification) {
        guard let info = note.userInfo else { return }
        if let parsed = AppleMusicNotificationParser.parse(info) {
            apply(parsed, source: .appleMusic)
        } else if SpotifyNotificationParser.isStoppedMarker(info) || AppleMusicNotificationParser.isStoppedMarker(info) {
            if activeSource == .appleMusic { apply(nil, source: .appleMusic) }
        }
    }

    private func handleSpotifyNotification(_ note: Notification) {
        guard let info = note.userInfo else { return }
        if let parsed = SpotifyNotificationParser.parse(info) {
            apply(parsed, source: .spotify)
        } else if SpotifyNotificationParser.isStoppedMarker(info) {
            if activeSource == .spotify { apply(nil, source: .spotify) }
        }
    }

    // MARK: - State application

    private func apply(_ info: TrackInfo?, source: MediaAppID) {
        activeSource = source
        if let info {
            if track?.identityKey != info.identityKey {
                var resolved = info
                if resolved.source == .spotify {
                    resolved.isFavorite = localFavorites.isFavorite(resolved.identityKey)
                }
                track = resolved
                let info = resolved
                artwork = nil
                artworkTint = nil
                artworkKey = nil
                lyrics = LyricsTrack(lines: [])
                lyricsKey = nil
                loadArtwork(for: info)
                loadLyrics(for: info)
            } else {
                var merged = info
                if merged.position == nil { merged.position = track?.position }
                track = merged
                if artwork == nil { loadArtwork(for: merged) } // retry after denial/grant
            }
            positionTimestamp = Date()
            if deniedSource == source { deniedSource = nil }
        } else {
            if track?.source == source {
                track = nil
                artwork = nil
                artworkTint = nil
                artworkKey = nil
            }
        }
        onPlayingChange?(track?.isPlaying == true)
        updatePolling()
    }

    private func loadLyrics(for info: TrackInfo) {
        guard lyricsKey != info.identityKey else { return }
        lyricsKey = info.identityKey
        guard let provider = provider(for: info.source) else { return }
        Task { [weak self] in
            guard let raw = await provider.fetchLyrics() else { return }
            await MainActor.run {
                guard let self, self.track?.identityKey == info.identityKey else { return }
                self.lyrics = LyricsParser.parse(raw)
            }
        }
    }

    /// Local favorites for players without a native like API (Spotify).
    private let localFavorites = FavoritesStore()

    /// Toggle favorite: Apple Music uses its native `favorited` property;
    /// Spotify (no like API via AppleScript) uses the local store.
    func toggleFavorite() {
        guard var t = track else { return }
        if t.source == .spotify {
            t.isFavorite = localFavorites.toggle(t.identityKey)
            track = t
            return
        }
        t.isFavorite.toggle()
        track = t
        guard let provider = activeProvider() else { return }
        do {
            let newValue = try provider.toggleFavorite()
            if var current = track {
                current.isFavorite = newValue
                track = current
            }
        } catch MediaError.permissionDenied(let source) {
            deniedSource = source
            if var current = track { current.isFavorite.toggle(); track = current } // revert optimism
        } catch {}
    }

    private func loadArtwork(for info: TrackInfo) {
        guard artworkKey != info.identityKey else { return }
        artworkKey = info.identityKey

        // 1) Artwork carried by the notification itself (works without
        //    Automation permission).
        if let data = info.artworkData, let image = NSImage(data: data) {
            artwork = image
            artworkTint = Self.averageColor(of: image)
            return
        }
        if let urlString = info.artworkURLString, let url = URL(string: urlString) {
            Task { [weak self] in
                let data = try? await URLSession.shared.data(from: url).0
                await MainActor.run {
                    guard let self, self.track?.identityKey == info.identityKey else { return }
                    if let data, let image = NSImage(data: data) {
                        self.artwork = image
                        self.artworkTint = Self.averageColor(of: image)
                    } else {
                        self.artworkKey = nil // allow retry on next refresh
                    }
                }
            }
            return
        }

        // 2) AppleScript artwork fetch (needs Automation; retryable).
        guard let provider = provider(for: info.source) else {
            artworkKey = nil
            return
        }
        Task { [weak self] in
            guard let data = await provider.fetchArtworkData(for: info),
                  let image = NSImage(data: data) else {
                await MainActor.run {
                    if self?.track?.identityKey == info.identityKey { self?.artworkKey = nil }
                }
                return
            }
            await MainActor.run {
                guard let self, self.track?.identityKey == info.identityKey else { return }
                self.artwork = image
                self.artworkTint = Self.averageColor(of: image)
            }
        }
    }

    // MARK: - Fetching / polling

    func refreshFull() async {
        if isDemoMode { return }
        for provider in providers where provider.isRunning { // retries even after a denial: permission may have been granted since
            do {
                if let info = try await provider.fetchState() {
                    apply(info, source: provider.source)
                    return
                } else if activeSource == provider.source {
                    apply(nil, source: provider.source)
                }
            } catch MediaError.permissionDenied(let source) {
                deniedSource = source
            } catch {
                // notRunning / noTrack / transient AppleScript errors: try next provider.
                continue
            }
        }
        // Nothing running produced state: clear a stale track if its app quit.
        if let current = track, !providers.contains(where: { $0.source == current.source && $0.isRunning }) {
            apply(nil, source: current.source)
        }
        updatePolling()
    }

    private func refreshPosition() async {
        if isDemoMode { return } // demo position extrapolates locally in displayPosition
        guard let provider = activeProvider() else { return }
        do {
            if let pos = try await provider.fetchPosition(), var t = track {
                t = t.withPosition(pos)
                track = t
                positionTimestamp = Date()
            }
        } catch MediaError.permissionDenied(let source) {
            deniedSource = source
        } catch {}
    }

    private func updatePolling() {
        let shouldPoll = isPlaying || panelExpanded
        if shouldPoll {
            guard pollingTask == nil else { return }
            pollingTask = Task { [weak self] in
                var tick = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, !Task.isCancelled else { break }
                    tick += 1
                    if tick % 5 == 0 { await self.refreshFull() } else { await self.refreshPosition() }
                }
            }
        } else {
            pollingTask?.cancel()
            pollingTask = nil
        }
    }

    private func observePanelState() {
        withObservationTracking {
            _ = viewModel.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.panelExpanded = self.viewModel.state == .expanded
                self.updatePolling()
                self.observePanelState()
            }
        }
    }

    // MARK: - Controls

    func togglePlayPause() {
        guard let provider = activeProvider() else { Task { await refreshFull() }; return }
        do {
            try provider.playPause()
            if var t = track { t.isPlaying.toggle(); track = t; positionTimestamp = Date() }
            onPlayingChange?(track?.isPlaying == true)
            scheduleRefresh()
        } catch MediaError.permissionDenied(let source) {
            deniedSource = source
        } catch { scheduleRefresh() }
    }

    func nextTrack() { send { try $0.nextTrack() } }
    func previousTrack() { send { try $0.previousTrack() } }

    func seek(to seconds: TimeInterval) {
        guard let provider = activeProvider() else { return }
        let clamped = SeekMath.clampedPosition(seconds, duration: track?.duration ?? 0)
        do {
            try provider.seek(to: clamped)
            if var t = track { t = t.withPosition(clamped); track = t }
            positionTimestamp = Date()
        } catch MediaError.permissionDenied(let source) {
            deniedSource = source
        } catch {}
    }

    private func send(_ command: (MediaProvider) throws -> Void) {
        guard let provider = activeProvider() else { Task { await refreshFull() }; return }
        do { try command(provider); scheduleRefresh() }
        catch MediaError.permissionDenied(let source) {
            deniedSource = source
        } catch { scheduleRefresh() }
    }

    private func scheduleRefresh() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            await self.refreshFull()
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Helpers

    public func isProviderRunning(_ source: MediaAppID) -> Bool {
        provider(for: source)?.isRunning ?? false
    }

    private func provider(for source: MediaAppID) -> MediaProvider? {
        providers.first { $0.source == source }
    }

    private func activeProvider() -> MediaProvider? {
        if let activeSource, let p = provider(for: activeSource), p.isRunning { return p }
        return providers.first { $0.isRunning }
    }

    /// Average color of an image (for the artwork-tinted shadow).
    static func averageColor(of image: NSImage) -> Color? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: 16, height: 16)
        let ctx = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return nil }
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, count = 0.0
        let bpr = rep.bytesPerRow
        for y in 0..<16 {
            for x in 0..<16 {
                let idx = y * bpr + x * 4
                let a = Double(data[idx + 3])
                if a < 10 { continue }
                rSum += Double(data[idx]); gSum += Double(data[idx + 1]); bSum += Double(data[idx + 2]); count += 1
            }
        }
        guard count > 0 else { return nil }
        return Color(red: rSum / count / 255.0, green: gSum / count / 255.0, blue: bSum / count / 255.0)
    }

    /// Debug aid: NOTCHDECK_DEMO_TRACK=1 seeds a fake playing track so the
    /// Home UI can be reviewed without a player running.
    private func setUpDemoTrack() {
        let demo = TrackInfo(
            title: "Hunnids", artist: "Demo Artist", album: "Demo Album",
            duration: 166, position: 42, isPlaying: true,
            source: .appleMusic, persistentID: "demo-1", isFavorite: true
        )
        lyrics = LyricsParser.parse("""
        Neon lights are calling through the night
        Every heartbeat syncing with the light
        We were running wild and running free
        Now the melody is carrying me
        """)
        track = demo
        activeSource = .appleMusic
        positionTimestamp = Date()
        viewModel.hasLiveActivity = true
        artworkTint = Color(red: 0.9, green: 0.2, blue: 0.35)
        let img = NSImage(size: NSSize(width: 240, height: 240))
        img.lockFocus()
        NSGradient(colors: [.systemPink, .systemPurple])?.draw(in: NSRect(x: 0, y: 0, width: 240, height: 240), angle: 135)
        NSGraphicsContext.restoreGraphicsStateIfNeeded()
        img.unlockFocus()
        artwork = img
    }
}

private extension NSGraphicsContext {
    static func restoreGraphicsStateIfNeeded() {
        // NSImage.lockFocus pairs with unlockFocus; nothing extra needed here.
    }
}
