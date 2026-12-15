import AppKit
import NotchDeckCore
import SwiftUI

/// Desktop-level interactive wallpaper (toggle in Settings): drifting
/// particle constellation with lyric words floating at some particles,
/// reacting gently to the pointer. Rendered in a window just below the
/// desktop icons and above the system wallpaper; ignores mouse events
/// (pointer position is read globally), pauses entirely when disabled
/// or the display sleeps, and samples at 30fps max (~90 particles).
struct InteractiveWallpaperView: View {
    @Bindable var media: MediaManager

    // Manual State backing (no @State macro — CLT build note).
    private var _store: State<ParticleStore>

    init(media: MediaManager) {
        self.media = media
        _store = State(initialValue: ParticleStore(count: 90))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            Canvas { ctx, size in
                let store = _store.wrappedValue
                let words = lyricWords()
                let mouse = pointerPosition(in: size)
                store.step(dt: 1.0 / 30.0, bounds: size, mouse: mouse, words: words)
                store.draw(in: &ctx)
            }
            .ignoresSafeArea()
        }
    }

    private func lyricWords() -> [String] {
        guard let track = media.track else { return [] }
        let (current, next) = media.lyrics.currentAndNext(at: media.displayPosition, duration: track.duration ?? 0)
        var words: [String] = []
        if let current { words.append(contentsOf: current.split(separator: " ").map(String.init)) }
        if let next { words.append(contentsOf: next.split(separator: " ").map(String.init)) }
        return Array(words.prefix(14))
    }

    private func pointerPosition(in size: CGSize) -> CGPoint {
        guard let screen = NSScreen.main else { return CGPoint(x: -9999, y: -9999) }
        let loc = NSEvent.mouseLocation // bottom-left origin, global
        // Convert to top-left-origin view coordinates.
        return CGPoint(x: loc.x - screen.frame.minX, y: screen.frame.maxY - loc.y)
    }
}

/// Reference-type particle state so Canvas redraws can step it without
/// @State struct churn. Owned by the view via manual State backing.
final class ParticleStore {
    struct Particle {
        var pos: CGPoint
        var vel: CGVector
        var radius: CGFloat
        var wordIndex: Int? // when non-nil, a lyric word floats here
    }

    private(set) var particles: [Particle] = []

    init(count: Int) {
        for i in 0..<count {
            particles.append(Particle(
                pos: CGPoint(x: CGFloat.random(in: 0...1600), y: CGFloat.random(in: 0...1000)),
                vel: CGVector(dx: CGFloat.random(in: -12...12), dy: CGFloat.random(in: -12...12)),
                radius: CGFloat.random(in: 1...2.6),
                wordIndex: i % 9 == 0 ? i / 9 : nil
            ))
        }
    }

    func step(dt: Double, bounds: CGSize, mouse: CGPoint, words: [String]) {
        for i in particles.indices {
            var p = particles[i]
            p.pos.x += p.vel.dx * dt
            p.pos.y += p.vel.dy * dt
            // Wrap at edges.
            if p.pos.x < -20 { p.pos.x = bounds.width + 20 }
            if p.pos.x > bounds.width + 20 { p.pos.x = -20 }
            if p.pos.y < -20 { p.pos.y = bounds.height + 20 }
            if p.pos.y > bounds.height + 20 { p.pos.y = -20 }
            // Gentle repulsion from the pointer.
            let dx = p.pos.x - mouse.x, dy = p.pos.y - mouse.y
            let dist = hypot(dx, dy)
            if dist > 0.1 && dist < 170 {
                let force = (170 - dist) / 170 * 26 * dt
                p.pos.x += dx / dist * force
                p.pos.y += dy / dist * force
            }
            particles[i] = p
        }
        // Reassign word slots from the current lyric words each frame
        // (cheap: only word-bearing particles carry indices).
        currentWords = words
    }

    private var currentWords: [String] = []

    func draw(in ctx: inout GraphicsContext) {
        // Connecting lines between near particles.
        for i in particles.indices {
            for j in (i + 1)..<particles.count {
                let a = particles[i].pos, b = particles[j].pos
                let d = hypot(a.x - b.x, a.y - b.y)
                if d < 130 {
                    var path = Path()
                    path.move(to: a)
                    path.addLine(to: b)
                    ctx.stroke(path, with: .color(.white.opacity(Double(1 - d / 130) * 0.22)),
                               style: StrokeStyle(lineWidth: 0.7))
                }
            }
        }
        // Particles + lyric words.
        for p in particles {
            let rect = CGRect(x: p.pos.x - p.radius, y: p.pos.y - p.radius,
                              width: p.radius * 2, height: p.radius * 2)
            ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.75)))
            if let idx = p.wordIndex, !currentWords.isEmpty {
                let word = currentWords[idx % currentWords.count]
                let text = Text(word)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                ctx.draw(text, at: CGPoint(x: p.pos.x + 8, y: p.pos.y - 8), anchor: .leading)
            }
        }
    }
}
