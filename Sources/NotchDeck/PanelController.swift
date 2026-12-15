import AppKit
import CoreGraphics
import NotchDeckCore
import SwiftUI

/// Owns the NSPanel and keeps its frame in sync with the view-model state:
/// collapsed = exact notch size, live = notch + wings, expanded = full panel.
/// Also resolves the target screen (built-in / mouse / primary) and detects
/// the physical notch via NSScreen safe-area insets + auxiliary areas.
@MainActor
final class PanelController {
    private let viewModel: NotchViewModel
    private let mediaManager: MediaManager
    private let calendarService: CalendarService
    private let timerManager: TimerManager
    private let shelfManager: ShelfManager
    private let statsManager: StatsManager
    private let clipboardManager: ClipboardManager
    private let colorManager: ColorHistoryManager
    // Drag-in detection state (cheap: only inspected while mouse is down
    // and near the notch; see handleDragMonitor).
    private var dragMouseDown = false
    private var dragAutoExpanded = false
    private var dropReceived = false
    private var panel: NotchPanel?
    private(set) var geometry = NotchGeometry(notchSize: NotchGeometry.simulatedNotchSize, isSimulated: true)
    private var observers: [NSObjectProtocol] = []
    private var mouseMonitors: [Any] = []

    init(viewModel: NotchViewModel, mediaManager: MediaManager, calendarService: CalendarService, timerManager: TimerManager, shelfManager: ShelfManager, statsManager: StatsManager, clipboardManager: ClipboardManager, colorManager: ColorHistoryManager) {
        self.viewModel = viewModel
        self.mediaManager = mediaManager
        self.calendarService = calendarService
        self.timerManager = timerManager
        self.shelfManager = shelfManager
        self.statsManager = statsManager
        self.clipboardManager = clipboardManager
        self.colorManager = colorManager

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.syncFrame(animated: false) }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.viewModel.collapse() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.syncFrame(animated: false) }
        })
        viewModel.onStateChange = { [weak self] _ in
            Task { @MainActor in self?.syncFrame(animated: true) }
        }
        installMouseMonitors()
        installDragMonitor()
        installSwipeMonitor()
    }

    // MARK: - Trackpad page swipe (two-finger horizontal scroll)

    private var swipeAccumX: Double = 0
    private var lastSwipeEventAt: Date = .distantPast
    private var lastPageChangeAt: Date = .distantPast

    private func installSwipeMonitor() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async { self?.handleScrollWheel(event) }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: handler) {
            mouseMonitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { event in
            handler(event)
            return event
        }) {
            mouseMonitors.append(l)
        }
    }

    private func handleScrollWheel(_ event: NSEvent) {
        guard viewModel.swipePagesEnabled, viewModel.state == .expanded else {
            swipeAccumX = 0
            return
        }
        let now = Date()
        if now.timeIntervalSince(lastSwipeEventAt) > 0.3 { swipeAccumX = 0 }
        lastSwipeEventAt = now
        swipeAccumX += event.deltaX
        guard abs(swipeAccumX) >= 28 else { return }
        guard now.timeIntervalSince(lastPageChangeAt) > 0.35 else { swipeAccumX = 0; return }
        lastPageChangeAt = now
        let goingNext = swipeAccumX < 0 // fingers swipe left -> next page
        swipeAccumX = 0
        let idx = PageSync.index(of: viewModel.selectedTab)
        let target = goingNext
            ? PageSync.next(from: idx, count: Phase1Tab.allCases.count)
            : PageSync.previous(from: idx, count: Phase1Tab.allCases.count)
        withAnimation(.easeInOut(duration: 0.22)) {
            viewModel.selectedTab = PageSync.tab(at: target)
        }
    }

    // MARK: - Drag-in detection (global monitor, gated)

    private static let acceptedDragTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .string, .png, .tiff, .pdf]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    private func installDragMonitor() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async { self?.handleDragMonitor(event) }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: handler) {
            mouseMonitors.append(monitor)
        }
    }

    private func handleDragMonitor(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragMouseDown = true
            dropReceived = false
        case .leftMouseDragged:
            guard dragMouseDown, shelfManager.autoExpandOnDrag, !dragAutoExpanded, let panel else { return }
            let loc = NSEvent.mouseLocation
            // Near the notch: within 90pt below the top edge and ±160pt
            // horizontally of the (collapsed) panel. Only then do we look
            // at the drag pasteboard — idle cost stays ~0.
            let nearNotch = loc.y > panel.frame.maxY - 90
                && loc.x > panel.frame.minX - 160
                && loc.x < panel.frame.maxX + 160
            guard nearNotch else { return }
            if shelfManager.dragPasteboardHasAcceptedTypes(NSPasteboard(name: .drag)) {
                shelfManager.dragHovering = true
                viewModel.selectedTab = .shelf
                viewModel.expand()
                dragAutoExpanded = true
            }
        case .leftMouseUp:
            dragMouseDown = false
            let wasAutoExpanded = dragAutoExpanded
            dragAutoExpanded = false
            if wasAutoExpanded && !dropReceived {
                shelfManager.dragHovering = false
                viewModel.collapse()
            }
            dropReceived = false
        default:
            break
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
    }

    // MARK: - Hover (global + local mouse-moved monitors)
    //
    // SwiftUI onHover is unreliable inside a non-activating NSPanel at the
    // menu-bar level, so hover is driven from AppKit: when the pointer is
    // inside the panel frame (inflated by a few points), expand after the
    // configured delay; when it leaves, collapse after a short grace.

    private func installMouseMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] _ in
            DispatchQueue.main.async { self?.handleMouseMoved() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) {
            mouseMonitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
            handler(event)
            return event
        }) {
            mouseMonitors.append(l)
        }
    }

    /// Edge-triggered hover state. Only transitions schedule work:
    /// entering schedules one expand (after the configured delay),
    /// leaving schedules one collapse (after a grace period). Moves
    /// within the same side are ignored, so resizing the panel under a
    /// stationary pointer can never re-trigger expand/collapse loops.
    private var pointerInside = false

    private func handleMouseMoved() {
        guard let panel else { return }
        let loc = NSEvent.mouseLocation
        // Inflate sideways/up a touch; the top edge is the screen edge,
        // and points at maxY are excluded by CGRect.contains, so also
        // treat "at the very top, within the panel's x-range" as inside.
        let rect = panel.frame.insetBy(dx: -8, dy: -8)
        let atTopEdge = loc.y >= panel.frame.maxY - 2
            && loc.x >= panel.frame.minX - 8 && loc.x <= panel.frame.maxX + 8
        let inside = rect.contains(loc) || atTopEdge

        guard inside != pointerInside else { return }
        pointerInside = inside

        viewModel.hoverWorkItem?.cancel()
        let vm = viewModel
        if inside {
            let work = DispatchWorkItem { vm.expand() }
            viewModel.hoverWorkItem = work
            let delay = vm.hoverDelay
            if delay > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                work.perform()
            }
        } else if vm.state == .expanded {
            let work = DispatchWorkItem { vm.collapse() }
            viewModel.hoverWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    func show() {
        syncFrame(animated: false)
        panel?.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    // MARK: - Screen / notch resolution

    func targetScreen() -> NSScreen {
        switch viewModel.displayMode {
        case .builtIn:
            return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
        case .mouse:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens[0]
        case .primary:
            return NSScreen.main ?? NSScreen.screens[0]
        }
    }

    /// Detect the physical notch: height from `safeAreaInsets.top`, width
    /// from the screen width minus the auxiliary (menu-bar-side) areas.
    /// Falls back to the simulated pill on notch-less displays.
    func detectNotch(on screen: NSScreen) -> NotchGeometry {
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0 else {
            return NotchGeometry(notchSize: NotchGeometry.simulatedNotchSize, isSimulated: true)
        }
        let frame = screen.frame
        let leftW = screen.auxiliaryTopLeftArea?.width ?? 0
        let rightW = screen.auxiliaryTopRightArea?.width ?? 0
        let notchW = frame.width - leftW - rightW
        guard notchW > 0 else {
            return NotchGeometry(notchSize: NotchGeometry.simulatedNotchSize, isSimulated: true)
        }
        return NotchGeometry(notchSize: CGSize(width: notchW, height: topInset), isSimulated: false)
    }

    // MARK: - Frame sync

    private var shrinkWorkItem: DispatchWorkItem?

    /// Single-clock frame sync (Bugfix A2): the window frame jumps to its
    /// final size instantly on expand/grow and SwiftUI alone animates the
    /// shape + content inside it. On shrink (collapse), the morph happens
    /// inside the current frame first and the window shrinks only after
    /// the morph completes — so window and shape can never disagree,
    /// produce double edges, or show an empty box mid-animation.
    func syncFrame(animated: Bool) {
        let screen = targetScreen()
        geometry = detectNotch(on: screen)
        // Dynamic expanded height: denied row on Home (+28) and the Timer
        // tab's controls/presets (+44) would otherwise clip at 180pt.
        if mediaManager.deniedSource != nil && viewModel.selectedTab == .home {
            geometry.expandedSize.height = 208
        } else if viewModel.selectedTab == .timer {
            geometry.expandedSize.height = 224
        }
        let target = geometry.frame(for: viewModel.state, in: screen.frame)

        guard let panel else {
            makePanel(initialFrame: target)
            return
        }
        // Refresh the SwiftUI content with the (possibly new) geometry so
        // shape params and live padding track display changes.
        if let hosting = panel.contentView as? NSHostingView<NotchView> {
            hosting.rootView = NotchView(viewModel: viewModel, media: mediaManager, calendar: calendarService, timer: timerManager, shelf: shelfManager, stats: statsManager, clipboard: clipboardManager, colors: colorManager, geometry: geometry)
        }
        panel.hasShadow = false // window shadow would outline the whole rect; SwiftUI shadows the shape only.

        guard panel.frame != target else {
            shrinkWorkItem?.cancel()
            return
        }
        guard animated else {
            shrinkWorkItem?.cancel()
            panel.setFrame(target, display: true)
            return
        }
        let isGrowing = panel.frame.width < target.width || panel.frame.height < target.height
        if viewModel.state == .expanded || isGrowing {
            shrinkWorkItem?.cancel()
            panel.setFrame(target, display: true)
            return
        }
        // Shrinking: delay the frame shrink until the SwiftUI morph settles.
        shrinkWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            panel.setFrame(target, display: true)
        }
        shrinkWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    private func makePanel(initialFrame: NSRect) {
        let panel = NotchPanel(contentRect: initialFrame)
        let hosting = DragHostingView(rootView: NotchView(viewModel: viewModel, media: mediaManager, calendar: calendarService, timer: timerManager, shelf: shelfManager, stats: statsManager, clipboard: clipboardManager, colors: colorManager, geometry: geometry))
        hosting.frame = initialFrame
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = [] // window frame is owned by PanelController, never by content fitting size
        panel.minSize = NSSize(width: 120, height: 28)
        hosting.registerForDraggedTypes(Self.acceptedDragTypes)
        hosting.onDragEntered = { [weak self] in
            guard let self else { return }
            shelfManager.dragHovering = true
            if shelfManager.autoExpandOnDrag {
                viewModel.selectedTab = .shelf
                viewModel.expand()
                dragAutoExpanded = true
            }
        }
        hosting.onDragExited = { [weak self] in
            guard let self else { return }
            shelfManager.dragHovering = false
            if dragAutoExpanded {
                let vm = viewModel
                let work = DispatchWorkItem { vm.collapse() }
                vm.hoverWorkItem?.cancel()
                vm.hoverWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        }
        hosting.onPerformDrag = { [weak self] sender in
            guard let self else { return false }
            shelfManager.dragHovering = false
            dropReceived = true
            dragAutoExpanded = false
            let pasteboard = sender.draggingPasteboard
            Task { await self.shelfManager.receiveDrag(from: pasteboard) }
            return true
        }
        panel.contentView = hosting
        panel.hasShadow = false
        self.panel = panel
        panel.orderFrontRegardless()
    }
}
