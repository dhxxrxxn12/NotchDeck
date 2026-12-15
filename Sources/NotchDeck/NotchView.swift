import NotchDeckCore
import SwiftUI

// Phase1Tab lives in NotchDeckCore (shared with the view model).

/// The island content. One ZStack: the morphing black shape, then content
/// per state. Shape params animate with the spec spring (response 0.4,
/// damping 0.8, ~0.35s) in sync with the AppKit window-frame animation.
struct NotchView: View {
    @Bindable var viewModel: NotchViewModel
    @Bindable var media: MediaManager
    @Bindable var calendar: CalendarService
    @Bindable var timer: TimerManager
    @Bindable var shelf: ShelfManager
    @Bindable var stats: StatsManager
    @Bindable var clipboard: ClipboardManager
    @Bindable var colors: ColorHistoryManager
    let geometry: NotchGeometry

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorContrast
    @Namespace private var tabNamespace
    // NOTE: viewModel.selectedTab and the pending hover work item live on the view
    // model (no @State here — see README "CLT build note").

    private var shapeParams: (topInset: Double, scoop: Double, bottomRadius: Double) {
        geometry.shapeParams(for: viewModel.state)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            NotchShape(size: geometry.size(for: viewModel.state),
                       topInset: shapeParams.topInset,
                       scoop: shapeParams.scoop,
                       bottomRadius: shapeParams.bottomRadius)
                .fill(Color.black)
                .shadow(color: viewModel.state == .expanded ? Color.black.opacity(0.55) : .clear,
                        radius: viewModel.state == .expanded ? 18 : 0,
                        y: viewModel.state == .expanded ? 6 : 0)
                .animation(reduceMotion ? .none : .spring(response: 0.4, dampingFraction: 0.8),
                           value: viewModel.state)

            content
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.8),
                           value: viewModel.state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // NOTE: no SwiftUI .onHover here — it flickers in a resizing
        // non-activating panel (frame changes re-fire enter/exit).
        // Hover is driven solely by PanelController's AppKit mouse
        // monitors with edge-triggered hysteresis. See PanelController.
        .onTapGesture { viewModel.toggle() }
    }

    /// Content fades/scales out in the first ~40% on collapse and fades in
    /// during the last ~60% on expand — never an empty or squashed box
    /// while the shape morphs underneath it.
    private var islandTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.96, anchor: .top))
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeOut(duration: 0.2).delay(0.13)),
            removal: .opacity
                .combined(with: .scale(scale: 0.96, anchor: .top))
                .animation(reduceMotion ? .easeInOut(duration: 0.1) : .easeIn(duration: 0.12))
        )
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .collapsed:
            EmptyView()
        case .live:
            liveContent.transition(islandTransition)
        case .expanded:
            expandedContent.transition(islandTransition)
        }
    }

    /// Live pill with priority: timer (running/paused/finished-pulse)
    /// outranks music; recording will outrank both in a later phase.
    @ViewBuilder
    private var liveContent: some View {
        if timer.state == .running || timer.state == .paused {
            timerPill
        } else if timer.state == .finished {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 13))
                Text("Timer done")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Image(systemName: "bell.fill")
                    .foregroundStyle(Color.white.opacity(0.7))
                    .font(.system(size: 11))
            }
            .padding(.horizontal, geometry.liveSidePadding + 10)
            .frame(height: geometry.notchSize.height)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            musicPill
        }
    }

    private var timerPill: some View {
        let _ = timer.tickRevision // subscribe to tick cadence for countdown redraws
        return HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(0.02, timer.progress))
                    .stroke(timer.state == .paused ? Color.gray : Color.orange,
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 21, height: 21)
            Text(timer.pillCountdownText)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
            if timer.state == .paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            Spacer()
        }
        .padding(.horizontal, geometry.liveSidePadding + 10)
        .frame(height: geometry.notchSize.height)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Album art left of the notch, audio-bars visualizer right of the
    /// notch (animates only while playing).
    private var musicPill: some View {
        HStack {
            Group {
                if let artwork = media.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.12)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(.white))
                }
            }
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            Spacer()
            AudioBarsView(isPlaying: media.isPlaying || media.track == nil, reduceMotion: reduceMotion)
        }
        .padding(.horizontal, geometry.liveSidePadding + 10)
        .frame(height: geometry.notchSize.height)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Expanded panel: tab bar with morphing glass capsule + tab content.
    /// Content starts below the physical notch band.
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if viewModel.liquidGlassEnabled, !reduceTransparency, #available(macOS 26, *) {
                GlassEffectContainer(spacing: 6) {
                    tabBar
                }
            } else {
                tabBar
            }

            if viewModel.selectedTab == .home {
                HomeView(media: media, calendar: calendar, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .timer {
                TimerView(timer: timer, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .shelf {
                ShelfView(shelf: shelf, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .stats {
                StatsView(stats: stats, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .calendar {
                CalendarView(calendar: calendar, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .colorPicker {
                ColorPickerView(colors: colors, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else if viewModel.selectedTab == .clipboard {
                ClipboardView(clipboard: clipboard, liquidGlassEnabled: viewModel.liquidGlassEnabled)
            } else {
                Text(viewModel.selectedTab.placeholderText)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Spacer(minLength: 0)
            }
        }
        .padding(.top, geometry.notchSize.height + 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topLeading) { pageDots }
    }

    /// Page-indicator dots in the notch band's left wing, synced with the
    /// selected tab (and swipe gestures). Tapping a dot jumps to its page.
    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(Array(Phase1Tab.allCases.enumerated()), id: \.element.id) { idx, tab in
                let isActive = PageSync.index(of: viewModel.selectedTab) == idx
                Button {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.22)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    Capsule()
                        .fill(Color.white.opacity(isActive ? 1 : 0.35))
                        .frame(width: isActive ? 14 : 5, height: 5)
                }
                .buttonStyle(.plain)
                .help(tab.rawValue)
                .accessibilityLabel(tab.rawValue)
            }
        }
        .padding(.leading, 14)
        .padding(.top, max(4, (geometry.notchSize.height - 5) / 2))
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.22), value: viewModel.selectedTab)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Phase1Tab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.22)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    selectedTabGlass(HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                        if viewModel.selectedTab == tab {
                            Text(tab.rawValue).font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(viewModel.selectedTab == tab ? selectedTabForeground : Color.white)
                    .padding(.horizontal, viewModel.selectedTab == tab ? 10 : 8)
                    .padding(.vertical, 5), selected: viewModel.selectedTab == tab)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .topTrailing) {
                    if tab == .shelf && !shelf.items.isEmpty {
                        Text(shelf.items.count > 99 ? "99+" : "\(shelf.items.count)")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.red))
                            .offset(x: 6, y: -6)
                    }
                }
            }
            Spacer()
            // Corner collapse affordance.
            Button { viewModel.collapse() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(width: 24, height: 24)
            }
            .notchGlass(cornerRadius: 12, interactive: true, enabled: viewModel.liquidGlassEnabled)
            .help("Collapse panel")
        }
    }

    /// Label color for the selected tab, chosen by WCAG relative luminance
    /// of the capsule tint: black text wins once the tint is light enough
    /// that black-on-tint contrast beats white-on-tint.
    private var selectedTabForeground: Color {
        let tint = media.artworkTint ?? Color.accentColor
        guard let rgb = NSColor(tint).usingColorSpace(.deviceRGB) else { return .white }
        func linear(_ c: CGFloat) -> Double {
            c <= 0.04045 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4)
        }
        let relLum = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        // (L + 0.05)^2 > 0.0525  <=>  black contrast exceeds white contrast.
        return relLum > 0.179 ? .black : .white
    }

    /// Wraps the selected tab's label in morphing Liquid Glass (macOS 26+,
    /// glassEffectID so the capsule glides between tabs); material glass
    /// below 26; solid fill for Reduce Transparency / glass off.
    /// The glass is applied to the label itself so icon+text render on top.
    @ViewBuilder
    private func selectedTabGlass<C: View>(_ content: C, selected: Bool) -> some View {
        if selected && viewModel.liquidGlassEnabled && !reduceTransparency {
            if #available(macOS 26, *) {
                content
                    .glassEffect(.regular.tint(media.artworkTint ?? Color.accentColor).interactive(true),
                                 in: Capsule())
                    .glassEffectID("selectedTab", in: tabNamespace)
            } else {
                content
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            }
        } else if selected {
            content.background(Capsule().fill(Color.white.opacity(colorContrast == .increased ? 0.28 : 0.16)))
        } else {
            content.background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }
}

/// Small animated audio-bars visualizer used in the live pill (and later
/// beside the player). Bars animate only while visible in the live state.
struct AudioBarsView: View {
    var isPlaying: Bool = true
    var reduceMotion: Bool = false
    // Manual State backing (no @State macro — see README "CLT build note").
    private var _animating: State<Bool>
    private let delays: [Double] = [0, 0.18, 0.36, 0.54]
    private let durations: [Double] = [0.55, 0.7, 0.6, 0.8]

    init(isPlaying: Bool = true, reduceMotion: Bool = false) {
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion
        _animating = State(initialValue: false)
    }

    private var shouldAnimate: Bool { isPlaying && !reduceMotion }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(isPlaying ? 1 : 0.35))
                    .frame(width: 3, height: 12)
                    .scaleEffect(y: barHeight(i), anchor: .bottom)
                    .animation(shouldAnimate
                               ? .easeInOut(duration: durations[i]).repeatForever(autoreverses: true).delay(delays[i])
                               : .none,
                               value: _animating.wrappedValue)
            }
        }
        .onAppear { _animating.wrappedValue = shouldAnimate }
        .onDisappear { _animating.wrappedValue = false }
        .onChange(of: isPlaying) { _, playing in
            _animating.wrappedValue = playing && !reduceMotion
        }
        .onChange(of: reduceMotion) { _, reduce in
            _animating.wrappedValue = isPlaying && !reduce
        }
    }

    private func barHeight(_ i: Int) -> Double {
        // Flat when nothing is playing (or Reduce Motion) — never animated,
        // never a fake "resting" pattern pretending playback is happening.
        guard isPlaying, !reduceMotion else { return 0.18 }
        return _animating.wrappedValue ? 1.0 : 0.35
    }
}
