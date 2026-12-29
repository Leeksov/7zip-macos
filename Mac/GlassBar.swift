import SwiftUI

/// The modern toolbar reuses the same actions and preferences as the classic bar.
struct GlassBar: View {
  let bar: Bar
  var canShowPlaces = true
  @AppStorage("showPlaces") private var showPlaces = true
  private static let symbols = [
    "plus", "tray.and.arrow.down", "checkmark.shield",
    "doc.on.doc", "arrowshape.turn.up.right", "trash", "info.circle",
  ]
  private static let views = [
    ("Large Icons", "square.grid.2x2"), ("Small Icons", "square.grid.3x3"),
    ("List", "list.bullet"), ("Details", "list.bullet.rectangle"),
  ]
  private var height: CGFloat { bar.big ? 38 : 32 }
  private var glyphSize: CGFloat { bar.big ? 16 : 14 }

  var body: some View {
    HStack(spacing: 8) {
      if canShowPlaces {
        Button {
          showPlaces.toggle()
        } label: {
          Image(systemName: "sidebar.left")
            .font(.system(size: glyphSize, weight: .medium))
            .frame(width: height + 4, height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(ToolbarHitStyle())
        .modifier(GlassToolbarSurface())
        .accessibilityLabel(tr("Places"))
        .accessibilityAddTraits(showPlaces ? .isSelected : [])
        .help(tr(showPlaces ? "Hide Sidebar" : "Show Sidebar"))
      }
      // Preserve the most important captions when a long translation or a
      // narrow split window leaves too little room to label every operation.
      ViewThatFits(in: .horizontal) {
        if bar.labels {
          actions(captions: 7)
          if bar.arcBar && bar.fileBar { actions(captions: 3) }
          if bar.arcBar { actions(captions: 1) }
        }
        actions(captions: 0)
      }
      Spacer(minLength: 0)
      controls
    }
    .padding(.horizontal, 14)
    .padding(.vertical, bar.big ? 9 : 7)
    .disabled(bar.p.busy || bar.p.loading)
  }

  private func actions(captions: Int) -> some View {
    HStack(spacing: 9) {
      if bar.arcBar {
        command(0, labeled: captions > 0)
          .modifier(GlassToolbarSurface(prominent: true))
        group(1...2, labeled: captions > 1)
      }
      if bar.fileBar { group(3...6, labeled: captions > 3) }
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private func group(_ range: ClosedRange<Int>, labeled: Bool) -> some View {
    HStack(spacing: 0) {
      ForEach(range, id: \.self) { i in
        if i != range.lowerBound { separator }
        command(i, labeled: labeled)
      }
    }
    .modifier(GlassToolbarSurface())
  }

  private var separator: some View {
    Rectangle().fill(.separator).frame(width: 0.5, height: height * 0.45)
  }

  private func isAvailable(_ index: Int) -> Bool {
    switch index {
    case 0: return !bar.p.inside || bar.p.mayWrite
    case 1, 2: return bar.p.inside || !bar.p.selection.isEmpty
    case 3: return !bar.p.selection.isEmpty
    case 4, 5: return !bar.p.selection.isEmpty && bar.p.mayWrite
    default: return true
    }
  }

  private func command(_ index: Int, labeled: Bool) -> some View {
    let title = tr(bar.toolbarLabels[index])
    return Button {
      bar.perform(index)
    } label: {
      HStack(spacing: 6) {
        Image(systemName: Self.symbols[index])
          .font(.system(size: glyphSize, weight: index == 0 ? .semibold : .medium))
          .symbolRenderingMode(.hierarchical)
        if labeled {
          Text(title).lineLimit(1).font(.system(size: bar.big ? 13 : 12, weight: .medium))
        }
      }
      .padding(.horizontal, labeled ? (index == 0 ? 15 : 10) : 0)
      .frame(minWidth: labeled ? nil : height + 4, minHeight: height)
      .contentShape(Capsule())
    }
    .buttonStyle(ToolbarHitStyle(prominent: index == 0, destructive: index == 5))
    .accessibilityLabel(title)
    .help(title)
    .disabled(!isAvailable(index))
  }

  private var controls: some View {
    HStack(spacing: 9) {
      HStack(spacing: 0) {
        layoutMenu
        separator
        Button {
          bar.dual.toggle()
        } label: {
          Image(systemName: bar.dual ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
            .font(.system(size: glyphSize, weight: .medium))
            .foregroundStyle(bar.dual ? Color.accentColor : .primary)
            .frame(width: height + 6, height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(ToolbarHitStyle())
        .accessibilityLabel(tr("2 Panels"))
        .accessibilityAddTraits(bar.dual ? .isSelected : [])
        .help(tr("2 Panels") + "  F9")
      }
      .modifier(GlassToolbarSurface())
      Button {
        bar.p.sheet = .settings
      } label: {
        Image(systemName: "gearshape")
          .font(.system(size: glyphSize, weight: .medium))
          .frame(width: height, height: height)
          .contentShape(Circle())
      }
      .buttonStyle(ToolbarHitStyle())
      .modifier(GlassToolbarSurface())
      .accessibilityLabel(tr("Options…"))
      .help(tr("Options…") + "  ⌘,")
    }
    .fixedSize()
  }

  private var layoutMenu: some View {
    let current = Self.views[max(0, min(3, bar.p.viewMode - 1))]
    return Menu {
      Picker(
        tr("View mode"),
        selection: Binding(
          get: { bar.p.viewMode }, set: { bar.p.viewMode = $0 }
        )
      ) {
        ForEach(0..<Self.views.count, id: \.self) { i in
          Label(tr(Self.views[i].0), systemImage: Self.views[i].1).tag(i + 1)
        }
      }.pickerStyle(.inline)
    } label: {
      Image(systemName: current.1)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.visible)
    .frame(width: height + 17, height: height)
    .contentShape(Capsule())
    .accessibilityLabel(tr("View mode"))
    .accessibilityValue(tr(current.0))
    .help(tr("View mode"))
  }
}

private struct GlassToolbarSurface: ViewModifier {
  var prominent = false
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorScheme) private var scheme

  @ViewBuilder func body(content: Content) -> some View {
    #if compiler(>=6.2)
      if #available(macOS 26, *), !opaque {
        if prominent {
          content.glassEffect(.regular.tint(Color.accentColor).interactive(), in: Capsule())
            .background(Color.accentColor.opacity(0.82), in: Capsule())
        } else {
          content.glassEffect(.regular, in: Capsule())
        }
      } else {
        fallback(content)
      }
    #else
      fallback(content)
    #endif
  }

  private func fallback(_ content: Content) -> some View {
    content.background {
      if prominent {
        Capsule().fill(Color.accentColor)
      } else if opaque {
        Capsule().fill(Color(nsColor: .controlBackgroundColor))
      } else {
        Capsule().fill(.regularMaterial)
      }
    }
    .overlay(
      Capsule().strokeBorder(.primary.opacity(scheme == .dark ? 0.16 : 0.1), lineWidth: 0.75)
        .allowsHitTesting(false)
    )
    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
  }
}

private struct ToolbarHitStyle: ButtonStyle {
  var prominent = false
  var destructive = false
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false

  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed && enabled
    let active = hovered && enabled
    let ink: Color = prominent ? .white : (destructive && active ? .red : .primary)
    return configuration.label
      .foregroundStyle(ink)
      .opacity(enabled ? 1 : 0.4)
      .background(Capsule().fill(ink.opacity(pressed ? 0.16 : active ? 0.08 : 0)))
      .onHover { hovered = $0 }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: active)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
  }
}
