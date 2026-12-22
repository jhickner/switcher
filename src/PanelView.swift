import SwiftUI

struct Palette {
    var ink: Color
    var detail: Color
    var hover: Color
    var glass: Color
    var border: Color
    var hairline: Color
    var tree: Color
    var capFill: Color
    var capBorder: Color
    var tint: Color
    var box: Color
    var sel: Color
    var accent: Color
    var drawerInk: Double

    static let blue = Color(red: 0x1E / 255, green: 0x5E / 255, blue: 1)

    static let light = Palette(
        ink: Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255),
        detail: Color(red: 0x8C / 255, green: 0x90 / 255, blue: 0x99 / 255),
        hover: Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255).opacity(0.055),
        glass: Color.white.opacity(0.86),
        border: Color.black.opacity(0.12),
        hairline: Color.black.opacity(0.08),
        tree: Color.black.opacity(0.16),
        capFill: Color.black.opacity(0.04),
        capBorder: Color.black.opacity(0.13),
        tint: blue.opacity(0.08),
        box: Color.black.opacity(0.035),
        sel: blue,
        accent: blue,
        drawerInk: 0.86)

    static let dark = Palette(
        ink: Color(red: 0xEC / 255, green: 0xEE / 255, blue: 0xF2 / 255),
        detail: Color(red: 0x8E / 255, green: 0x93 / 255, blue: 0x9C / 255),
        hover: Color.white.opacity(0.07),
        glass: Color(red: 0.11, green: 0.115, blue: 0.13).opacity(0.84),
        border: Color.white.opacity(0.14),
        hairline: Color.white.opacity(0.09),
        tree: Color.white.opacity(0.2),
        capFill: Color.white.opacity(0.06),
        capBorder: Color.white.opacity(0.16),
        tint: Color(red: 0x5B / 255, green: 0x8C / 255, blue: 1).opacity(0.14),
        box: Color.white.opacity(0.04),
        sel: Color(red: 0x2A / 255, green: 0x5C / 255, blue: 0xEC / 255),
        accent: Color(red: 0x6E / 255, green: 0x9A / 255, blue: 1),
        drawerInk: 0.76)
}

enum Fonts {
    static func name(_ size: CGFloat = 13) -> Font { .custom("Inter-Medium", size: size) }
    static func body(_ size: CGFloat = 12) -> Font { .custom("Inter-Regular", size: size) }
    static func mono(_ size: CGFloat = 11) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
    static func key(_ text: String, _ size: CGFloat) -> Text {
        guard text.hasPrefix("⇧") else { return Text(text).font(mono(size)) }
        return Text("⇧").font(.system(size: size + 0.5, weight: .medium)).kerning(1) + Text(text.dropFirst()).font(mono(size))
    }
}

struct PanelView: View {
    @ObservedObject var c: Controller

    var p: Palette { c.dark ? .dark : .light }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 1) {
                ForEach(c.blocks) { b in
                    BlockView(c: c, b: b, p: p).zIndex(c.hover == b.id ? 1 : 0)
                }
            }
            .padding(.top, 5)
            .padding(.bottom, 2)
            Rectangle().fill(p.hairline).frame(height: 1)
            FooterView(c: c, p: p).frame(height: 30)
        }
        .padding(.horizontal, 5)
        .padding(.bottom, 2)
        .frame(width: panelWidth, height: c.height, alignment: .top)
        .modifier(Glass(p: p))
    }
}

struct BlockView: View {
    @ObservedObject var c: Controller
    let b: Block
    let p: Palette

    var body: some View {
        switch b {
        case .row(let r):
            RowView(c: c, r: r, p: p)
        case .hairline:
            Rectangle().fill(p.hairline).frame(height: 1).frame(height: 9)
        }
    }
}

struct Glass: ViewModifier {
    let p: Palette

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.glass))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.border, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct FanView: View {
    @ObservedObject var c: Controller

    var p: Palette { c.dark ? .dark : .light }

    var body: some View {
        if let f = c.fan {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: Fan.gap) {
                    ForEach(f.shown) { col in
                        ColumnView(c: c, col: col, p: p)
                            .frame(width: f.columnWidth, height: f.columnHeight, alignment: .top)
                            .zIndex(col.rows.contains { $0.id == c.hover } || col.header.id == c.hover ? 1 : 0)
                    }
                }
                if f.scrolls {
                    HStack(spacing: 0) {
                        if f.before > 0 { more("←  \(f.before) more \(f.before == 1 ? "window" : "windows")", -f.count) }
                        Spacer(minLength: 8)
                        if f.after > 0 { more("\(f.after) more \(f.after == 1 ? "window" : "windows")  →", f.count) }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 5)
                    .frame(height: Fan.stripHeight)
                }
            }
            .padding(Fan.pad)
            .frame(width: f.width, height: f.height, alignment: .top)
            .modifier(Glass(p: p))
        }
    }

    func more(_ text: String, _ d: Int) -> some View {
        Text(text).font(Fonts.body(12)).foregroundColor(p.detail)
            .contentShape(Rectangle())
            .onTapGesture { c.scrollColumns(d) }
    }
}

struct ColumnView: View {
    @ObservedObject var c: Controller
    let col: Column
    let p: Palette

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 0) {
                Text(col.header.name).font(Fonts.name(12)).foregroundColor(p.ink)
                Spacer(minLength: 8)
                if !col.header.detail.isEmpty { Text(col.header.detail).padding(.trailing, 8) }
                Text(col.header.count).monospacedDigit()
                if c.hover == col.header.id && col.header.tab != nil {
                    HoverIcon(c: c, id: col.header.id, symbol: "xmark", action: "close", tip: "Close window", key: "⇧W", below: true, p: p)
                        .padding(.leading, 4)
                        .padding(.trailing, -4)
                }
            }
            .font(Fonts.body(11))
            .foregroundColor(p.detail)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: col.header.height)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.hover == col.header.id ? p.hover : .clear))
            .contentShape(Rectangle())
            .onHover { c.setHover(col.header.id, $0) }
            .onTapGesture { c.click(col.header.id) }
            .zIndex(c.hover == col.header.id ? 1 : 0)
            ForEach(col.rows) { r in ItemView(c: c, r: r, p: p).zIndex(c.hover == r.id ? 1 : 0) }
            if col.above + col.below > 0 {
                HStack(spacing: 0) {
                    if col.above > 0 { Text("↑ \(col.above) more") }
                    Spacer(minLength: 8)
                    if col.below > 0 { Text("↓ \(col.below) more") }
                }
                .font(Fonts.body(11))
                .foregroundColor(p.detail)
                .padding(.horizontal, 8)
                .frame(height: 21)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.box))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.hairline, lineWidth: 0.5))
        .contentShape(Rectangle())
        .onHover { on in
            if on { c.hoverColumn = col.id } else if c.hoverColumn == col.id { c.hoverColumn = nil }
        }
    }
}

struct ItemView: View {
    @ObservedObject var c: Controller
    let r: Row
    let p: Palette

    var selected: Bool { c.sel == r.id }
    var hovered: Bool { c.hover == r.id && !selected }
    var active: Bool { r.tab?.active == true }

    var body: some View {
        HStack(spacing: 0) {
            AppIcon(image: r.kind == .tab ? c.world.favicon(r.host) : c.world.icon(r.bundle), size: 14,
                    fallback: r.kind == .tab ? "globe" : "macwindow", tint: selected ? .white.opacity(0.72) : p.detail)
                .padding(.trailing, 8)
            Text(r.name)
                .font(active ? Fonts.name(12.5) : Fonts.body(12.5))
                .foregroundColor(selected ? .white : p.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            trailing.fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: r.height)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? p.sel : hovered ? p.hover : active ? p.tint : .clear))
        .contentShape(Rectangle())
        .onHover { c.setHover(r.id, $0) }
        .onTapGesture { c.click(r.id) }
    }

    @ViewBuilder var trailing: some View {
        if selected && c.hints {
            HStack(spacing: 4) {
                ForEach(c.actions(r), id: \.0) { a in Cap(text: a.0, onBlue: true, p: p) }
            }
        } else if hovered {
            HStack(spacing: 2) {
                if r.kind == .tab {
                    HoverIcon(c: c, id: r.id, symbol: r.marked ? "arrow.down.right.square" : "arrow.up.forward.square",
                              action: "pop", tip: r.marked ? "Fold back into Chrome" : "Pop out", key: "P", p: p)
                }
                HoverIcon(c: c, id: r.id, symbol: "xmark", action: "close", tip: r.kind == .tab ? "Close tab" : "Close window", key: "W", p: p)
            }
            .padding(.trailing, -4)
        } else {
            HStack(spacing: 6) {
                if !r.detail.isEmpty {
                    Text(r.detail).font(Fonts.body(11)).foregroundColor(selected ? .white.opacity(0.72) : p.detail)
                }
                if r.marked {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 11, weight: .medium))
                        .foregroundColor(selected ? .white.opacity(0.72) : p.detail)
                }
                if active { Circle().fill(selected ? .white : p.accent).frame(width: 6, height: 6) }
            }
        }
    }
}

struct AppIcon: View {
    let image: NSImage?
    let size: CGFloat
    let fallback: String
    var tint: Color = .gray

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: fallback).font(.system(size: size * 0.8)).foregroundColor(tint).frame(width: size, height: size)
        }
    }
}

struct RowView: View {
    @ObservedObject var c: Controller
    let r: Row
    let p: Palette

    var selected: Bool { c.sel == r.id }
    var hovered: Bool { c.hover == r.id && !selected && r.selectable }
    var inside: Bool { r.kind == .app && c.fan?.pid == r.pid && c.column != nil }
    var ink: Color { selected ? .white : p.ink }
    var detail: Color { selected ? Color.white.opacity(0.72) : p.detail }

    var body: some View {
        HStack(spacing: 0) {
            leading
            Text(r.name)
                .font(r.drawer && r.kind == .app ? Fonts.body(13) : Fonts.name(13))
                .foregroundColor(r.drawer && r.kind == .app && !selected ? ink.opacity(p.drawerInk) : ink)
                .strikethrough(r.struck, color: ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            if !r.detail.isEmpty && r.name.count < 28 {
                Text(r.detail)
                    .font(Fonts.body(12))
                    .foregroundColor(detail)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 8)
            }
            Spacer(minLength: 8)
            trailing.fixedSize().layoutPriority(2)
        }
        .padding(.horizontal, 8)
        .frame(height: r.height)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? p.sel : hovered ? p.hover : inside ? p.tint : .clear)
        )
        .opacity(r.struck ? 0.38 : 1)
        .contentShape(Rectangle())
        .onHover { c.setHover(r.id, $0) }
        .onTapGesture { c.click(r.id) }
    }

    @ViewBuilder var leading: some View {
        switch r.kind {
        case .app:
            AppIcon(image: c.world.icon(r.bundle), size: 18, fallback: "app")
                .padding(.trailing, 9)
        case .popped:
            Color.clear.frame(width: 27, height: r.height)
                .overlay(Tree(last: r.treeLast, color: selected ? Color.white.opacity(0.5) : p.tree).frame(width: 27, height: r.height + 2))
            AppIcon(image: c.world.favicon(r.host), size: 14, fallback: "globe", tint: detail)
                .padding(.trailing, 9)
        case .channel:
            Color.clear.frame(width: 27, height: r.height)
                .overlay(Tree(last: r.treeLast, color: selected ? Color.white.opacity(0.5) : p.tree).frame(width: 27, height: r.height + 2))
            Image(systemName: r.chan?.dm == true ? "person.fill" : "number")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(selected ? .white : p.accent)
                .frame(width: 14, height: 14)
                .padding(.trailing, 9)
        case .group, .tab, .window:
            EmptyView()
        }
    }

    @ViewBuilder var trailing: some View {
        if selected && c.hints {
            HStack(spacing: 4) {
                ForEach(c.actions(r), id: \.0) { a in Cap(text: a.0, onBlue: true, p: p) }
            }
        } else if r.fresh {
            Pill(text: "New", selected: selected, p: p)
        } else if hovered && r.kind == .app {
            HStack(spacing: 2) {
                HoverIcon(c: c, id: r.id, symbol: r.drawer ? "tray.and.arrow.up" : "tray.and.arrow.down", action: "move",
                          tip: r.drawer ? "Move \(r.name) to Desk" : "Move \(r.name) to Drawer", key: "M", p: p)
                HoverIcon(c: c, id: r.id, symbol: "eye.slash", action: "never", tip: "Never show \(r.name)", key: "N", p: p)
                HoverIcon(c: c, id: r.id, symbol: "xmark", action: "close", tip: "Close window", key: "W", p: p)
            }
        } else if hovered && r.kind == .popped {
            HStack(spacing: 2) {
                HoverIcon(c: c, id: r.id, symbol: "arrow.down.right.square",
                          action: "pop", tip: "Fold back into Chrome", key: "P", p: p)
                HoverIcon(c: c, id: r.id, symbol: "xmark", action: "close", tip: "Close tab", key: "W", p: p)
            }
        } else if !r.count.isEmpty {
            Text(r.count).font(Fonts.body(11)).monospacedDigit().foregroundColor(detail)
        }
    }
}

struct Tree: View {
    let last: Bool
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let x: CGFloat = 9.5
            var path = Path()
            path.move(to: CGPoint(x: x, y: 1))
            path.addLine(to: CGPoint(x: x, y: last ? size.height / 2 : size.height))
            path.move(to: CGPoint(x: x, y: size.height / 2))
            path.addLine(to: CGPoint(x: x + 8, y: size.height / 2))
            ctx.stroke(path, with: .color(color), lineWidth: 1)
        }
    }
}

struct Cap: View {
    let text: String
    let onBlue: Bool
    let p: Palette

    var body: some View {
        Fonts.key(text, 10.5)
            .foregroundColor(onBlue ? .white : p.ink)
            .frame(minWidth: 18, minHeight: 18)
            .padding(.horizontal, text.count > 1 ? 4 : 0)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(onBlue ? Color.white.opacity(0.2) : p.capFill))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(onBlue ? Color.clear : p.capBorder, lineWidth: 0.5))
    }
}

struct Pill: View {
    let text: String
    let selected: Bool
    let p: Palette

    var body: some View {
        Text(text)
            .font(Fonts.name(11))
            .foregroundColor(selected ? .white : p.accent)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(selected ? Color.white.opacity(0.2) : p.accent.opacity(0.12)))
    }
}

struct HoverIcon: View {
    @ObservedObject var c: Controller
    let id: String
    let symbol: String
    let action: String
    let tip: String
    let key: String
    var below = false
    let p: Palette

    var over: Bool { c.hoverIcon == id + " " + action }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(p.ink.opacity(over ? 0.9 : 0.6))
            .frame(width: 22, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(over ? p.hover.opacity(2) : .clear))
            .contentShape(Rectangle())
            .onHover { if $0 { c.hoverIcon = id + " " + action } else if over { c.hoverIcon = nil } }
            .onTapGesture { c.iconAction(id, action) }
            .overlay(alignment: .bottomTrailing) {
                if over {
                    HStack(spacing: 8) {
                        Text(tip).font(Fonts.name(11.5)).foregroundColor(.white)
                        Fonts.key(key, 10).foregroundColor(.white.opacity(0.55))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.09)))
                    .fixedSize()
                    .offset(x: 6, y: below ? 26 : -24)
                    .allowsHitTesting(false)
                }
            }
    }
}

struct FooterView: View {
    @ObservedObject var c: Controller
    let p: Palette

    var body: some View {
        HStack(spacing: 0) {
            switch c.footer {
            case .info(let left, let key, let label):
                Text(left).font(Fonts.body(12)).foregroundColor(p.detail)
                Spacer(minLength: 8)
                Cap(text: key, onBlue: false, p: p)
                Text(label).font(Fonts.body(12)).foregroundColor(p.detail).padding(.leading, 6)
            case .hints(let items):
                ForEach(Array(items.enumerated()), id: \.offset) { i, a in
                    if i > 0 { Spacer(minLength: 6) }
                    Fonts.key(a.0, 11).foregroundColor(p.ink)
                    Text(a.1).font(Fonts.body(12)).foregroundColor(p.detail).padding(.leading, 5).lineLimit(1)
                }
            case .toast(let t):
                Image(systemName: t.icon)
                    .font(.system(size: 13))
                    .foregroundColor(t.icon.hasPrefix("eye") ? p.ink : p.accent)
                    .padding(.trailing, 7)
                Text(t.text).font(Fonts.name(12)).foregroundColor(p.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                if !t.sub.isEmpty {
                    Text(t.mono ? "  " + t.sub : " · " + t.sub)
                        .font(t.mono ? Fonts.mono(10.5) : Fonts.body(12))
                        .foregroundColor(p.detail)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if t.undo {
                    HStack(spacing: 6) {
                        Cap(text: "Z", onBlue: false, p: p)
                        Text("Undo").font(Fonts.body(12)).foregroundColor(p.detail)
                    }
                    .fixedSize()
                    .layoutPriority(2)
                }
            }
        }
        .padding(.horizontal, 8)
    }
}
