import AppKit
import NotchDeckCore
import SwiftUI

/// Shelf tab: grid of dragged-in items with QuickLook thumbnails,
/// multi-select (click / Cmd / Shift), drag-out, and actions.
/// Fits the 640x180 expanded panel under the tab bar.
struct ShelfView: View {
    @Bindable var shelf: ShelfManager
    var liquidGlassEnabled: Bool = true

    // Manual State backing (no @State macro — see README "CLT build note").
    private var _selection: State<Set<UUID>>
    private var _lastSelectedIndex: State<Int?>
    private var _confirmClear: State<Bool>

    init(shelf: ShelfManager, liquidGlassEnabled: Bool = true) {
        self.shelf = shelf
        self.liquidGlassEnabled = liquidGlassEnabled
        _selection = State(initialValue: [])
        _lastSelectedIndex = State(initialValue: nil)
        _confirmClear = State(initialValue: false)
    }

    private var selectedItems: [ShelfItem] {
        shelf.items.filter { _selection.wrappedValue.contains($0.id) }
    }
    private var actionTargets: [ShelfItem] {
        selectedItems.isEmpty ? shelf.items : selectedItems
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if shelf.items.isEmpty {
                emptyDropZone
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, item in
                            tile(for: item, index: index)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }

            if let message = shelf.statusMessage {
                Text(message)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            actionsRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onKeyPress(.space) {
            guard !selectedItems.isEmpty else { return .ignored }
            shelf.quickLook(selectedItems)
            return .handled
        }
        .confirmationDialog("Clear the entire shelf?", isPresented: _confirmClear.wrappedValueBinding) {
            Button("Clear All", role: .destructive) { shelf.clearAll() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Empty state

    private var emptyDropZone: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.white.opacity(shelf.dragHovering ? 0.85 : 0.35),
                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(shelf.dragHovering ? 0.12 : 0.04)))
            .overlay(
                VStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Text("Drag files, images, text or links onto the notch")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Text("Items stay on this Mac")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            )
            .frame(maxWidth: .infinity)
            .frame(height: 74)
            .frame(maxHeight: .infinity)
    }

    // MARK: - Tiles

    private func tile(for item: ShelfItem, index: Int) -> some View {
        ShelfTile(item: item,
                  thumbnail: shelf.fallbackIcon(for: item),
                  isMissing: shelf.isMissing(item),
                  isSelected: _selection.wrappedValue.contains(item.id),
                  liquidGlassEnabled: liquidGlassEnabled,
                  onRemove: { shelf.removeItems(ids: [item.id]) },
                  makeDragItems: { shelf.dragItems(for: dragTargets(for: item)) },
                  onDragEnded: { success in
                      if success && shelf.removeAfterDragOut {
                          shelf.removeItems(ids: Set(dragTargets(for: item).map(\.id)))
                      }
                  },
                  onMouseDown: { event in
                      handleSelect(item, at: index, flags: event.modifierFlags)
                      if event.clickCount == 2 { shelf.open(item) }
                  })
    }

    private func dragTargets(for item: ShelfItem) -> [ShelfItem] {
        if _selection.wrappedValue.contains(item.id) && selectedItems.count > 1 {
            return selectedItems
        }
        return [item]
    }

    private func handleSelect(_ item: ShelfItem, at index: Int, flags: NSEvent.ModifierFlags) {
        if flags.contains(.command) {
            if _selection.wrappedValue.contains(item.id) {
                _selection.wrappedValue.remove(item.id)
            } else {
                _selection.wrappedValue.insert(item.id)
            }
            _lastSelectedIndex.wrappedValue = index
        } else if flags.contains(.shift), let last = _lastSelectedIndex.wrappedValue {
            let lo = min(last, index), hi = max(last, index)
            if !flags.contains(.command) { _selection.wrappedValue = [] }
            for i in lo...hi where shelf.items.indices.contains(i) {
                _selection.wrappedValue.insert(shelf.items[i].id)
            }
        } else {
            _selection.wrappedValue = [item.id]
            _lastSelectedIndex.wrappedValue = index
        }
    }

    // MARK: - Actions row

    private var actionsRow: some View {
        HStack(spacing: 12) {
            actionButton("AirDrop", systemImage: "wifi") { shelf.airDrop(actionTargets) }
            actionButton("Copy", systemImage: "doc.on.doc") { shelf.copyItems(actionTargets) }
            actionButton("Reveal", systemImage: "folder") {
                if let first = actionTargets.first { shelf.reveal(first) }
            }
            actionButton("Open", systemImage: "arrow.up.forward.app") {
                if let first = actionTargets.first { shelf.open(first) }
            }
            actionButton("Quick Look", systemImage: "eye") { shelf.quickLook(actionTargets) }
            Spacer()
            Text("\(shelf.items.count) item\(shelf.items.count == 1 ? "" : "s")")
                .font(.system(size: 9.5))
                .foregroundStyle(Color.white.opacity(0.45))
            Button("Clear All") { _confirmClear.wrappedValue = true }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.red.opacity(0.9))
                .disabled(shelf.items.isEmpty)
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 10.5))
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white.opacity(0.8))
        .disabled(shelf.items.isEmpty)
    }
}

// MARK: - Tile

struct ShelfTile: View {
    let item: ShelfItem
    let thumbnail: NSImage
    let isMissing: Bool
    let isSelected: Bool
    var liquidGlassEnabled: Bool = true
    var onRemove: () -> Void = {}
    var makeDragItems: () -> [NSDraggingItem] = { [] }
    var onDragEnded: (Bool) -> Void = { _ in }
    var onMouseDown: (NSEvent) -> Void = { _ in }

    // Manual State backing (CLT workaround).
    private var _hovering: State<Bool>

    init(item: ShelfItem, thumbnail: NSImage, isMissing: Bool, isSelected: Bool, liquidGlassEnabled: Bool = true,
         onRemove: @escaping () -> Void = {},
         makeDragItems: @escaping () -> [NSDraggingItem] = { [] },
         onDragEnded: @escaping (Bool) -> Void = { _ in },
         onMouseDown: @escaping (NSEvent) -> Void = { _ in }) {
        self.item = item
        self.thumbnail = thumbnail
        self.isMissing = isMissing
        self.isSelected = isSelected
        self.liquidGlassEnabled = liquidGlassEnabled
        self.onRemove = onRemove
        self.makeDragItems = makeDragItems
        self.onDragEnded = onDragEnded
        self.onMouseDown = onMouseDown
        _hovering = State(initialValue: false)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 3) {
                TileDragSourceViewRepresentable(image: thumbnail,
                                                makeDragItems: makeDragItems,
                                                onDragEnded: onDragEnded,
                                                onMouseDown: onMouseDown)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .opacity(isMissing ? 0.35 : 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                    )
                Text(item.displayName)
                    .font(.system(size: 9))
                    .foregroundStyle(isMissing ? Color.white.opacity(0.4) : Color.white.opacity(0.85))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .frame(height: 19, alignment: .top)
                if isMissing {
                    Text("file missing")
                        .font(.system(size: 8))
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .notchGlass(cornerRadius: 9, interactive: true, enabled: liquidGlassEnabled)

            if _hovering.wrappedValue || isMissing {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.white.opacity(0.85))
                        .background(Circle().fill(Color.black.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .offset(x: 2, y: -2)
                .help("Remove from shelf")
            }
        }
        .onHover { _hovering.wrappedValue = $0 }
    }
}

// MARK: - AppKit drag source for tile thumbnails (drag OUT)
//
// SwiftUI's .draggable(NSItemProvider) requires Transferable conformance
// that NSItemProvider doesn't have on macOS, so tiles drag out via a real
// NSDraggingSource: mouseDown selects, dragging past the threshold starts
// a system drag session carrying the selected items as file URLs.

final class TileDragSourceView: NSImageView, NSDraggingSource {
    var makeDragItems: (() -> [NSDraggingItem])?
    var onDragEnded: ((Bool) -> Void)?
    var onMouseDownEvent: ((NSEvent) -> Void)?
    private var dragSession: NSDraggingSession?

    override func mouseDown(with event: NSEvent) {
        onMouseDownEvent?(event)
        guard let makeDragItems else { return }
        let items = makeDragItems()
        guard !items.isEmpty else { return }
        for item in items {
            item.draggingFrame = bounds
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        dragSession = session
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragSession = nil
        onDragEnded?(operation != [])
    }
}

struct TileDragSourceViewRepresentable: NSViewRepresentable {
    let image: NSImage
    let makeDragItems: () -> [NSDraggingItem]
    let onDragEnded: (Bool) -> Void
    let onMouseDown: (NSEvent) -> Void

    func makeNSView(context: Context) -> TileDragSourceView {
        let view = TileDragSourceView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        view.image = image
        view.makeDragItems = makeDragItems
        view.onDragEnded = onDragEnded
        view.onMouseDownEvent = onMouseDown
        return view
    }

    func updateNSView(_ view: TileDragSourceView, context: Context) {
        view.image = image
        view.makeDragItems = makeDragItems
        view.onDragEnded = onDragEnded
        view.onMouseDownEvent = onMouseDown
    }
}
