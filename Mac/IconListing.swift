import AppKit
import SwiftUI

struct IconListing: View {
  let rows: [Entry]
  @Binding var selection: Set<String>
  let mode: Int
  let open: (Entry) -> Void
  let up: () -> Void
  let remove: () -> Void
  let activate: () -> Void
  var archive: Bool = true
  var promise: ListingDrag.Promise? = nil
  var dropInto: ListingDrag.Destination? = nil

  @Environment(\.colorScheme) private var scheme
  @AppStorage("macOS27Style") private var modern = false
  @AppStorage("showParent") private var showParent = true
  @AppStorage("realIcons") private var realIcons = true
  @AppStorage("gridLines") private var gridLines = false
  @AppStorage("singleClick") private var singleClick = false
  @AppStorage("alternativeSelection") private var alternativeSelection = false
  @AppStorage("sortKey") private var sortKey = "name"
  private var start: Int { showParent ? 0 : 1 }
  @FocusState private var focused: Bool
  @State private var ordered: [Entry] = []
  @State private var orderedArchive = true
  @State private var cursor = -1
  @State private var anchor = -1
  @State private var order = ListingOrder()
  @State private var metadataCache: MetadataCache?

  /// Keep one group so switching between file and folder counts, or the two
  /// date columns, does not re-read the same directory.
  private struct MetadataCache {
    let source: [Entry]
    let group: String
    let values: [String: ListingMetadata]
  }

  private struct Request: Equatable {
    let rows: [Entry]
    let order: ListingOrder
    let archive: Bool
  }

  /// Keep hover state inside each visible tile. Moving the pointer should not
  /// invalidate the grid or re-evaluate selection for every other visible cell.
  private struct TileHighlight: ViewModifier {
    let modern: Bool
    let selected: Bool
    let tint: Color
    @State private var hovered = false

    func body(content: Content) -> some View {
      if modern {
        content
          .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(
              selected ? tint : hovered ? Color.primary.opacity(0.06) : Color.clear)
          }
          .contentShape(Rectangle()).onHover { hovered = $0 }
      } else {
        content
          .background(selected ? tint : (hovered ? tint.opacity(0.48) : .clear))
          .overlay(Rectangle().strokeBorder(selected ? Color.blue.opacity(0.48) : .clear))
          .contentShape(Rectangle())
          .onHover { hovered = $0 }
      }
    }
  }

  private var large: Bool { mode == 1 }
  private var list: Bool { mode == 3 }
  private var dark: Bool { scheme == .dark }
  private var highlight: Color {
    if modern { return Color(nsColor: .selectedContentBackgroundColor) }
    return dark ? Color(red: 0.13, green: 0.31, blue: 0.49) : Color(red: 0.80, green: 0.91, blue: 1)
  }

  private func choose(_ index: Int, modifiers: EventModifiers = []) {
    activate()
    focused = true
    cursor = index
    if index == 0 {
      selection = []
      anchor = 0
      return
    }
    guard ordered.indices.contains(index - 1) else { return }
    let id = ordered[index - 1].id
    if modifiers.contains(.shift), anchor > 0, anchor <= ordered.count {
      let span = ordered[(min(anchor, index) - 1)...(max(anchor, index) - 1)]
      selection = Set(span.map(\.id))
    } else {
      anchor = index
      if modifiers.contains(.command) || modifiers.contains(.control) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
      } else {
        selection = [id]
      }
    }
  }

  private func enter(_ i: Int) {
    if i == 0 && showParent {
      up()
    } else if ordered.indices.contains(i - 1) {
      open(ordered[i - 1])
    }
  }

  private func handle(_ key: KeyPress, stride: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
    var i = max(cursor, 0)
    if key.modifiers.contains(.control),
      let code = key.key.character.unicodeScalars.first?.value,
      let property = ListingOrder.shortcut(Int(code) - 0xF703)
    {
      order = ListingOrder(
        key: property, ascending: order.key == property ? !order.ascending : true)
      return .handled
    }
    let insert = key.key.character.unicodeScalars.first?.value == 0xF727
    if (insert || key.key == .space)
      && key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty
    {
      guard !ordered.isEmpty else { return .handled }
      let current = cursor < 0 ? 1 : cursor
      if current > 0 { choose(current, modifiers: .command) }
      cursor = min(current + (insert ? 1 : 0), ordered.count)
      anchor = cursor
      proxy.scrollTo(cursor)
      return .handled
    }
    switch key.key {
    case .upArrow where key.modifiers.contains(.command): up()
    case .downArrow where key.modifiers.contains(.command): enter(cursor)
    case .return: enter(cursor)
    case .delete: if key.modifiers.contains(.command) { remove() } else { up() }
    case .deleteForward: if !selection.isEmpty { remove() }
    case "a" where key.modifiers.contains(.command) || key.modifiers.contains(.control):
      selection = Set(ordered.map(\.id))
    case "*": selection = Set(ordered.map(\.id)).subtracting(selection)
    case "+" where key.modifiers.contains(.shift): selection = Set(ordered.map(\.id))
    case "-" where key.modifiers.contains(.shift): selection = []
    case .upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end, .pageUp, .pageDown:
      switch key.key {
      case .upArrow: i -= list ? 1 : stride
      case .downArrow: i += list ? 1 : stride
      case .leftArrow: i -= list ? stride : 1
      case .rightArrow: i += list ? stride : 1
      case .pageUp: i -= stride * max(1, list ? 1 : 4)
      case .pageDown: i += stride * max(1, list ? 1 : 4)
      case .home: i = start
      default: i = ordered.count
      }
      guard ordered.count >= start else { return .handled }
      i = min(max(i, start), ordered.count)
      if alternativeSelection && !key.modifiers.contains(.shift) {
        cursor = i
        anchor = i
      } else {
        if key.modifiers.contains(.shift), anchor <= 0 { anchor = 1 }
        choose(i, modifiers: key.modifiers)
      }
      proxy.scrollTo(i)
    default: return .ignored
    }
    return .handled
  }

  @ViewBuilder private func icon(_ entry: Entry?) -> some View {
    let size: CGFloat = modern ? (large ? 58 : 20) : (large ? 36 : 16)
    if modern {
      Image(nsImage: ListingIcons.modernIcon(entry, realIcons: realIcons))
        .resizable().scaledToFit().frame(width: size, height: size)
    } else if let file = entry, !file.folder {
      Image(nsImage: ListingIcons.file(realIcons ? file.name : "")).resizable().frame(
        width: size, height: size)
    } else {
      ZStack(alignment: .topLeading) {
        Rectangle().fill(Color(red: 0.90, green: 0.62, blue: 0.12)).frame(
          width: size * 0.43, height: size * 0.2)
        Rectangle().fill(Color(red: 0.94, green: 0.68, blue: 0.14)).padding(.top, size * 0.1)
        Rectangle().fill(Color(red: 1, green: 0.92, blue: 0.68)).padding(.horizontal, 1).padding(
          .top, size * 0.17)
        Rectangle().fill(
          LinearGradient(
            colors: [
              Color(red: 1, green: 0.87, blue: 0.43), Color(red: 1, green: 0.76, blue: 0.24),
            ], startPoint: .top, endPoint: .bottom)
        ).padding(.top, size * 0.27)
      }.frame(width: size * 0.90, height: size * 0.73).frame(width: size, height: size)
    }
  }

  /// Use an AppKit drag source because SwiftUI onDrag cannot supply an
  /// NSFilePromiseProvider or a separate pasteboard item for every selected row.
  private struct TileDrag: NSViewRepresentable {
    let entry: Entry
    let items: () -> [NSDraggingItem]
    let click: (NSEvent) -> Void
    let rightClick: () -> Void
    let drop: ListingDrag.Destination?
    func makeNSView(context: Context) -> TileView {
      let view = TileView()
      view.setAccessibilityElement(false)
      return view
    }
    func updateNSView(_ view: TileView, context: Context) {
      view.cell = self
      let accept = entry.folder && drop != nil
      if view.accepts != accept {
        view.accepts = accept
        if accept {
          view.registerForDraggedTypes([.fileURL])
        } else {
          view.unregisterDraggedTypes()
        }
      }
    }

    final class TileView: NSView, NSDraggingSource {
      var cell: TileDrag?
      var accepts = false
      private var down: NSEvent?
      private var targeting = false { didSet { needsDisplay = true } }

      override func mouseDown(with event: NSEvent) {
        // Defer selection until mouse up. Dragging a selected item must
        // preserve the full selection, including in single-click mode.
        down = event
      }
      override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        if let down, bounds.contains(convert(event.locationInWindow, from: nil)) {
          cell?.click(down)
        }
      }
      override func rightMouseDown(with event: NSEvent) {
        cell?.rightClick()
        super.rightMouseDown(with: event)
      }
      override func mouseDragged(with event: NSEvent) {
        guard let down, let cell else { return }
        let a = event.locationInWindow
        let b = down.locationInWindow
        guard hypot(a.x - b.x, a.y - b.y) >= 4 else { return }
        self.down = nil
        let writers = cell.items()
        guard !writers.isEmpty else { return }
        let point = convert(a, from: nil)
        for writer in writers {
          var frame = writer.draggingFrame
          frame.origin = CGPoint(x: point.x - 12, y: point.y - 12)
          writer.draggingFrame = frame
        }
        let session = beginDraggingSession(with: writers, event: event, source: self)
        session.draggingFormation = .stack
      }
      func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
      ) -> NSDragOperation { .copy }

      override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        targeting =
          accepts && (sender.draggingSource as? TileView) !== self
          && sender.draggingSourceOperationMask.contains(.copy)
          && sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
        return targeting ? .copy : []
      }
      override func draggingExited(_ sender: NSDraggingInfo?) { targeting = false }
      override func draggingEnded(_ sender: NSDraggingInfo) { targeting = false }
      override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { targeting = false }
        guard let cell, cell.entry.folder, let drop = cell.drop,
          let files = ListingDrag.files(sender.draggingPasteboard)
        else { return false }
        return drop(files, cell.entry)
      }
      override func draw(_ dirtyRect: NSRect) {
        guard targeting else { return }
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
      }
    }
  }

  private func dragItems(_ item: Entry, index: Int) -> [NSDraggingItem] {
    guard archive == orderedArchive else { return [] }
    let group = ListingDrag.selected(item, among: ordered, ids: selection)
    var result = [NSDraggingItem]()
    for element in group {
      guard let writer = ListingDrag.writer(element, archive: archive, promise: promise) else {
        return []
      }
      let image =
        modern
        ? ListingIcons.modernIcon(element, realIcons: realIcons)
        : (element.folder ? ListingIcons.folder : ListingIcons.file(realIcons ? element.name : ""))
      let drag = NSDraggingItem(pasteboardWriter: writer)
      drag.setDraggingFrame(NSRect(x: 0, y: 0, width: 24, height: 24), contents: image)
      result.append(drag)
    }
    if !selection.contains(item.id) {
      choose(index)
    } else {
      activate()
      focused = true
    }
    return result
  }

  private func cell(_ i: Int) -> some View {
    let entry = ordered.indices.contains(i - 1) ? ordered[i - 1] : nil
    let name = entry?.name ?? ".."
    let selected = entry.map { selection.contains($0.id) } ?? (cursor == 0 && selection.isEmpty)
    let layout =
      large
      ? AnyLayout(VStackLayout(spacing: modern ? 6 : 3))
      : AnyLayout(HStackLayout(spacing: modern ? 7 : 5))
    return layout {
      icon(entry)
      Text(verbatim: name).font(.system(size: modern && !large ? 13 : 12)).lineLimit(large ? 2 : 1)
        .multilineTextAlignment(large ? .center : .leading)
    }
    .foregroundStyle(
      modern && selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary
    )
    .padding(.horizontal, modern ? 8 : 4)
    .padding(.top, large ? (modern ? 7 : 4) : 0)
    .frame(maxWidth: .infinity, alignment: large ? .center : .leading)
    .frame(height: large ? (modern ? 110 : 82) : smallHeight, alignment: large ? .top : .center)
    .modifier(TileHighlight(modern: modern, selected: selected, tint: highlight))
    .overlay(
      Rectangle().strokeBorder(gridLines ? Color.gray.opacity(0.25) : .clear).allowsHitTesting(
        false)
    )
    .overlay {
      if let entry {
        TileDrag(
          entry: entry, items: { dragItems(entry, index: i) },
          click: { event in
            var modifiers: EventModifiers = []
            if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if alternativeSelection && !singleClick { modifiers.insert(.control) }
            if event.clickCount == 1 { choose(i, modifiers: modifiers) }
            if (singleClick && modifiers.isEmpty && event.clickCount == 1)
              || (!singleClick && event.clickCount == 2)
            {
              enter(i)
            }
          },
          rightClick: {
            if !selection.contains(entry.id) { choose(i) } else { activate() }
          }, drop: dropInto)
      } else {
        Color.clear.contentShape(Rectangle()).onTapGesture(count: singleClick ? 1 : 2) {
          choose(i)
          enter(i)
        }
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: modern ? 9 : 0).strokeBorder(
        focused && cursor == i ? Color.accentColor : Color.clear
      )
      .allowsHitTesting(false)
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: name))
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction {
      choose(i)
      enter(i)
    }
    .help(name)
    .id(i)
  }

  private var smallHeight: CGFloat { modern ? 30 : 21 }
  private var padding: CGFloat { modern ? 10 : 4 }

  var body: some View {
    GeometryReader { geo in
      let columnWidth: CGFloat = large ? (modern ? 118 : 97) : (modern ? 210 : 195)
      let length =
        list
        ? (geo.size.height - 2 * padding) / smallHeight
        : (geo.size.width - 2 * padding) / columnWidth
      let count = max(1, Int(length))
      ScrollViewReader { proxy in
        ScrollView(list ? .horizontal : .vertical) {
          if list {
            LazyHGrid(
              rows: Array(repeating: GridItem(.fixed(smallHeight), spacing: 0), count: count),
              spacing: 4
            ) {
              ForEach(start..<(ordered.count + 1), id: \.self) { i in cell(i).frame(width: 214) }
            }.padding(padding)
          } else {
            LazyVGrid(
              columns: Array(
                repeating: GridItem(.flexible(), spacing: modern ? 6 : 2), count: count),
              spacing: modern ? 5 : 1
            ) {
              ForEach(start..<(ordered.count + 1), id: \.self) { i in cell(i) }
            }.padding(padding)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress { handle($0, stride: count, proxy: proxy) }
        .onChange(of: ListingOrder.property(sortKey, archive: archive), initial: true) { _, key in
          order = ListingOrder(key: key)
        }
        .task(id: Request(rows: rows, order: order, archive: archive)) {
          let current = rows
          if orderedArchive != archive { ordered = [] }
          orderedArchive = archive
          let sort = ListingOrder(
            key: ListingOrder.property(order.key, archive: archive), ascending: order.ascending)
          if archive || metadataCache?.source != current { metadataCache = nil }
          let result: [Entry]
          if sort.metadataGroup == nil && (current.count < 512 || sort.key == "unsorted") {
            guard let sorted = try? sort.sorted(current) else { return }
            result = sorted
          } else {
            ordered = sort.metadataGroup == nil ? [] : current
            let cached = metadataCache?.group == sort.metadataGroup ? metadataCache?.values : nil
            guard let sorted = await sort.backgroundSort(current, cached: cached ?? [:]),
              !Task.isCancelled
            else { return }
            if let group = sort.metadataGroup {
              metadataCache = MetadataCache(source: current, group: group, values: sorted.metadata)
            }
            result = sorted.rows
          }
          ordered = result
          let first = selection.isEmpty ? nil : result.firstIndex { selection.contains($0.id) }
          cursor = first.map { $0 + 1 } ?? -1
          anchor = cursor
          proxy.scrollTo(max(cursor, start))
        }
      }
    }
    .background(
      modern ? Color(nsColor: .controlBackgroundColor) : (dark ? Color(white: 0.125) : Color.white)
    )
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(verbatim: tr("File list")))
  }
}
