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

  @Environment(\.colorScheme) private var scheme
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
    let selected: Bool
    let tint: Color
    @State private var hovered = false

    func body(content: Content) -> some View {
      content
        .background(selected ? tint : (hovered ? tint.opacity(0.48) : .clear))
        .overlay(Rectangle().strokeBorder(selected ? Color.blue.opacity(0.48) : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
  }

  private var large: Bool { mode == 1 }
  private var list: Bool { mode == 3 }
  private var dark: Bool { scheme == .dark }
  private var highlight: Color {
    dark ? Color(red: 0.13, green: 0.31, blue: 0.49) : Color(red: 0.80, green: 0.91, blue: 1)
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
    let size: CGFloat = large ? 36 : 16
    if let file = entry, !file.folder {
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

  private struct LocalFileDrag: ViewModifier {
    let path: String?

    @ViewBuilder func body(content: Content) -> some View {
      if let path, path.hasPrefix("/") {
        content.onDrag { NSItemProvider(object: NSURL(fileURLWithPath: path)) }
      } else {
        content
      }
    }
  }

  private func cell(_ i: Int) -> some View {
    let entry = ordered.indices.contains(i - 1) ? ordered[i - 1] : nil
    let name = entry?.name ?? ".."
    let selected = entry.map { selection.contains($0.id) } ?? (cursor == 0 && selection.isEmpty)
    let layout = large ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 5))
    return layout {
      icon(entry)
      Text(verbatim: name).font(.system(size: 12)).lineLimit(large ? 2 : 1)
        .multilineTextAlignment(large ? .center : .leading)
    }
    .padding(.horizontal, 4)
    .padding(.top, large ? 4 : 0)
    .frame(maxWidth: .infinity, alignment: large ? .center : .leading)
    .frame(height: large ? 82 : 21, alignment: large ? .top : .center)
    .modifier(TileHighlight(selected: selected, tint: highlight))
    .overlay(
      Rectangle().strokeBorder(gridLines ? Color.gray.opacity(0.25) : .clear).allowsHitTesting(
        false)
    )
    .onTapGesture {
      var modifiers: EventModifiers = []
      if NSEvent.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
      if NSEvent.modifierFlags.contains(.command) { modifiers.insert(.command) }
      if alternativeSelection && !singleClick { modifiers.insert(.control) }
      choose(i, modifiers: modifiers)
      if singleClick && modifiers.isEmpty { enter(i) }
    }
    .simultaneousGesture(TapGesture(count: 2).onEnded { if !singleClick { enter(i) } })
    .overlay(
      Rectangle().strokeBorder(focused && cursor == i ? Color.accentColor : Color.clear)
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
    .modifier(LocalFileDrag(path: archive || orderedArchive ? nil : entry?.id))
    .id(i)
  }

  var body: some View {
    GeometryReader { geo in
      let length = list ? (geo.size.height - 8) / 21 : (geo.size.width - 8) / (large ? 97 : 195)
      let count = max(1, Int(length))
      ScrollViewReader { proxy in
        ScrollView(list ? .horizontal : .vertical) {
          if list {
            LazyHGrid(
              rows: Array(repeating: GridItem(.fixed(21), spacing: 0), count: count), spacing: 4
            ) {
              ForEach(start..<(ordered.count + 1), id: \.self) { i in cell(i).frame(width: 214) }
            }.padding(4)
          } else {
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: count), spacing: 1
            ) {
              ForEach(start..<(ordered.count + 1), id: \.self) { i in cell(i) }
            }.padding(4)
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
    .background(dark ? Color(white: 0.125) : Color.white)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(verbatim: tr("File list")))
  }
}
