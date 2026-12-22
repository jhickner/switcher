import Cocoa
import SwiftUI

enum Key: String, CaseIterable {
    case optTab = "opt-tab", optShiftTab = "opt-shift-tab", tab, shiftTab = "shift-tab"
    case up, down, left, right, grave, w, shiftW = "shift-w", q, m, n, p, z, esc, ret = "return", release
}

enum Kind: String { case app, popped, group, tab, window, channel }

struct Row: Identifiable, Equatable {
    var id: String
    var kind: Kind
    var name: String
    var detail = ""
    var count = ""
    var pid: Int32 = 0
    var bundle = ""
    var tab: Tab?
    var chan: Chan?
    var wid: UInt32 = 0
    var drawer = false
    var struck = false
    var fresh = false
    var marked = false
    var treeLast = false
    var host = ""
    var jump = ""

    var selectable: Bool { !struck }
    var height: CGFloat {
        switch kind {
        case .app: return drawer ? 26 : 28
        case .popped, .tab, .window, .channel: return 24
        case .group: return 24
        }
    }
}

struct Column: Identifiable {
    var id: String
    var header: Row
    var items: [Row]
    var start = 0
    var cap = 0

    var rows: ArraySlice<Row> { items[start..<min(items.count, start + cap)] }
    var above: Int { start }
    var below: Int { max(0, items.count - start - cap) }
    var current: Row { items.first { $0.tab?.active == true } ?? items[0] }

    func height(_ n: Int) -> CGFloat { 8 + 25 + CGFloat(n) * 25 - 1 + (items.count > n ? 22 : 0) }
}

struct Fan {
    static let pad: CGFloat = 5
    static let gap: CGFloat = 5
    static let idealWidth: CGFloat = 250
    static let minWidth: CGFloat = 180
    static let stripHeight: CGFloat = 24

    var pid: Int32
    var columns: [Column]
    var first = 0
    var count = 0
    var columnWidth: CGFloat = 0
    var columnHeight: CGFloat = 0

    var shown: ArraySlice<Column> { columns[first..<(first + count)] }
    var before: Int { first }
    var after: Int { columns.count - first - count }
    var scrolls: Bool { count < columns.count }
    var width: CGFloat { Fan.width(count, columnWidth) }
    var height: CGFloat { columnHeight + Fan.pad * 2 + (scrolls ? Fan.stripHeight : 0) }

    static func width(_ n: Int, _ w: CGFloat) -> CGFloat { CGFloat(n) * (w + gap) - gap + pad * 2 }
}

enum Block: Identifiable {
    case row(Row)
    case hairline

    var id: String {
        switch self {
        case .row(let r): return r.id
        case .hairline: return "hairline"
        }
    }

    var height: CGFloat {
        switch self {
        case .row(let r): return r.height
        case .hairline: return 9
        }
    }
}

struct Toast: Equatable {
    var icon: String
    var text: String
    var sub = ""
    var mono = false
    var undo = true
}

enum Footer {
    case info(String, String, String)
    case hints([(String, String)])
    case toast(Toast)
}

let panelWidth: CGFloat = 344
let fanGap: CGFloat = 8
let screenMargin: CGFloat = 8

final class Controller: ObservableObject {
    @Published var blocks: [Block] = []
    @Published var sel: String?
    @Published var hover: String?
    @Published var hoverIcon: String?
    @Published var hints = false
    @Published var toast: Toast?
    @Published var drawerOpen = false
    @Published var fan: Fan?
    @Published var shown = false
    @Published var dark = false { didSet { if dark != oldValue { onAppearance?() } } }
    var systemDark: () -> Bool = { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    var onAppearance: (() -> Void)?

    var open = false
    var nav: [String] = []
    var deskNav: [String] = []
    var drawerNav: [String] = []
    var drawerCount = 0
    var rowsByID: [String: Row] = [:]
    var struck: Set<String> = []
    var fresh: Set<String> = []
    var undo: [(Config, String?)] = []
    var pinned: [String: Group] = [:]
    var hoverColumn: String?
    var screen: () -> CGRect = { CGRect(x: 0, y: 0, width: 1512, height: 944) }
    private(set) var area = CGRect.zero
    private(set) var origin = CGPoint.zero
    private var offsets: [String: Int] = [:]
    private var firstColumn = 0
    private var followed = ""
    private var scrollRest = CGSize.zero

    let world: World
    let store: ConfigStore
    let clock: Clock
    var onShow: (() -> Void)?
    var onHide: (() -> Void)?
    var onLayout: (() -> Void)?
    private var hintTimer: Timer1?
    private var showTimer: Timer1?

    init(world: World, store: ConfigStore, clock: Clock) {
        self.world = world
        self.store = store
        self.clock = clock
        world.onChange = { [weak self] in self?.build() }
        applyAppearance()
        build()
    }

    var config: Config { store.config }

    func applyAppearance() {
        switch config.appearance.lowercased() {
        case "dark": dark = true
        case "light": dark = false
        default: dark = systemDark()
        }
    }

    var height: CGFloat {
        5 + blocks.reduce(0) { $0 + $1.height } + CGFloat(max(0, blocks.count - 1)) + 2 + 1 + 30 + 2
    }

    private func place() {
        area = screen()
        let windows = max(1, Set(world.tabs.map { $0.window }).count)
        let need = panelWidth + fanGap + Fan.width(windows, Fan.idealWidth)
        origin.x = max(area.minX + screenMargin, min(area.midX - panelWidth / 2, area.maxX - screenMargin - need)).rounded()
        origin.y = min(area.maxY - screenMargin, area.midY + height / 2 + area.height * 0.06).rounded()
    }

    private func owner(_ id: String) -> AppEntry? {
        if let r = rowsByID[id] { return world.apps.first { $0.pid == r.pid } }
        if id.hasPrefix("l:") { return world.apps.first { $0.bundle == chromeBundle } }
        return world.apps.first { $0.windows.contains { "w:\($0.id)" == id } }
    }

    private func columns(_ app: AppEntry) -> [Column] {
        let cfg = config
        if cfg.never.contains(app.bundle) { return [] }
        if app.bundle == chromeBundle {
            var order: [Int] = []
            for t in world.tabs where !order.contains(t.window) { order.append(t.window) }
            return order.enumerated().map { i, w in
                let own = world.tabs.filter { $0.window == w }
                let marked = own.filter { !cfg.rules(matching: $0.url).isEmpty }
                let rest = own.filter { cfg.rules(matching: $0.url).isEmpty }
                let items = (marked + rest).enumerated().map { j, t in
                    Row(id: "l:\(t.id)", kind: .tab, name: t.title.isEmpty ? t.host : t.title, pid: app.pid, bundle: app.bundle, tab: t, marked: j < marked.count, host: t.host)
                }
                let front = own.first { $0.active } ?? own[0]
                return Column(id: "c:\(w)", header: Row(id: "g:\(w)", kind: .group, name: order.count > 1 ? "Window \(i + 1)" : "Window", detail: front.minimized == true ? "minimized" : "",
                                                       count: "\(own.count)", pid: app.pid, bundle: app.bundle, tab: front), items: items)
            }
        }
        guard app.windows.count > 1 else { return [] }
        let items = app.windows.map { w in
            Row(id: "w:\(w.id)", kind: .window, name: w.title.isEmpty ? app.name : w.title, detail: w.minimized ? "minimized" : "", pid: app.pid, bundle: app.bundle, wid: w.id)
        }
        return [Column(id: "c:\(app.pid)", header: Row(id: "g:\(app.pid)", kind: .group, name: "Windows", count: "\(items.count)", pid: app.pid, bundle: app.bundle), items: items)]
    }

    private func buildFan() {
        let old = fan
        var next: Fan?
        if open, let s = sel, let app = owner(s) {
            let cols = columns(app)
            if !cols.isEmpty { next = layoutFan(Fan(pid: app.pid, columns: cols), fresh: old?.pid != app.pid) }
        }
        if next == nil && old == nil { return }
        fan = next
        if old?.width != next?.width || old?.height != next?.height { onLayout?() }
    }

    private func layoutFan(_ base: Fan, fresh: Bool) -> Fan {
        var f = base
        if fresh {
            offsets = [:]
            firstColumn = 0
            followed = ""
        }
        let n = f.columns.count
        let inner = area.maxX - screenMargin - origin.x - panelWidth - fanGap - Fan.pad * 2
        f.count = max(1, min(n, Int((inner + Fan.gap) / (Fan.minWidth + Fan.gap))))
        f.columnWidth = min(Fan.idealWidth, ((inner - CGFloat(f.count - 1) * Fan.gap) / CGFloat(f.count)).rounded(.down))
        let room = origin.y - area.minY - screenMargin - Fan.pad * 2 - (f.scrolls ? Fan.stripHeight : 0)
        let at = f.columns.firstIndex { $0.items.contains { $0.id == sel } }
        let follow = followed != sel
        followed = sel ?? ""
        if follow, let at { firstColumn = min(at, max(firstColumn, at - f.count + 1)) }
        firstColumn = max(0, min(firstColumn, n - f.count))
        f.first = firstColumn
        for i in f.columns.indices {
            var c = f.columns[i]
            let all = c.items.count
            c.cap = c.height(all) <= room ? all : max(1, Int((room - 54) / 25))
            var start = offsets[c.id] ?? 0
            let want = i == at ? sel : offsets[c.id] == nil ? c.current.id : nil
            if follow || i != at, let want, let k = c.items.firstIndex(where: { $0.id == want }) {
                let edge = min(2, (c.cap - 1) / 2)
                start = min(k - edge, max(start, k + edge - c.cap + 1))
            }
            c.start = max(0, min(start, all - c.cap))
            offsets[c.id] = c.start
            f.columns[i] = c
        }
        f.columnHeight = f.columns.map { $0.height($0.cap) }.max() ?? 0
        return f
    }

    func scroll(_ id: String, _ d: Int) {
        guard let c = fan?.columns.first(where: { $0.id == id }) else { return }
        offsets[id] = max(0, min(c.start + d, c.items.count - c.cap))
        buildFan()
    }

    func scrollColumns(_ d: Int) {
        guard fan != nil else { return }
        firstColumn += d
        buildFan()
    }

    func wheel(_ dx: CGFloat, _ dy: CGFloat, precise: Bool) {
        if abs(dx) > abs(dy) {
            scrollRest.width -= precise ? dx / 90 : dx
            let n = Int(scrollRest.width)
            scrollRest.width -= CGFloat(n)
            if n != 0 { scrollColumns(n) }
        } else {
            scrollRest.height -= precise ? dy / 25 : dy
            let n = Int(scrollRest.height)
            scrollRest.height -= CGFloat(n)
            if n != 0, let h = hoverColumn { scroll(h, n) }
        }
    }

    func row(_ id: String?) -> Row? {
        guard let id else { return nil }
        if let r = rowsByID[id] { return r }
        for c in fan?.columns ?? [] {
            if c.header.id == id { return c.header }
            if let r = c.items.first(where: { $0.id == id }) { return r }
        }
        return nil
    }

    var column: Int? { fan?.columns.firstIndex { $0.items.contains { $0.id == sel } } }

    private func select(_ id: String?) {
        sel = id
        buildFan()
    }

    func build() {
        let cfg = config
        let tabs = world.tabs
        var desk: [Block] = [], drawer: [Block] = []
        var dn: [String] = [], wn: [String] = []
        var byID: [String: Row] = [:]
        var drawerApps = 0
        for app in world.apps {
            let rid = "a:" + app.bundle
            let never = cfg.never.contains(app.bundle)
            if never && !struck.contains(rid) { continue }
            let chrome = app.bundle == chromeBundle
            var g = cfg.group(app.bundle, hasWindows: !app.windows.isEmpty || (chrome && !tabs.isEmpty))
            if !cfg.desk.contains(app.bundle) && !cfg.drawer.contains(app.bundle) {
                if open, let p = pinned[app.bundle] { g = p } else if open { pinned[app.bundle] = g }
            }
            let inDrawer = g == .drawer
            var r = Row(id: rid, kind: .app, name: app.name, pid: app.pid, bundle: app.bundle, drawer: inDrawer, struck: never)
            if chrome {
                r.detail = tabs.first { $0.active }?.title ?? app.title
                r.count = tabs.isEmpty ? "" : "\(tabs.count)"
            } else {
                r.detail = app.title
                r.count = app.windows.count > 1 ? "\(app.windows.count)" : ""
            }
            if r.detail.replacingOccurrences(of: "\u{200E}", with: "") == app.name { r.detail = "" }
            if never { r.detail = "hidden" }
            var blocks: [Block] = []
            var ids: [String] = []
            let popped = chrome ? tabs.filter { !cfg.rules(matching: $0.url).isEmpty } : []
            blocks = [.row(r)]
            ids = never ? [] : [rid]
            if !never {
                for (i, t) in popped.enumerated() {
                    let id = "t:\(t.id)"
                    let pr = Row(id: id, kind: .popped, name: t.title, detail: t.host, pid: app.pid, bundle: app.bundle, tab: t, drawer: inDrawer, fresh: fresh.contains(id), treeLast: i == popped.count - 1, host: t.host)
                    blocks.append(.row(pr))
                    ids.append(id)
                    byID[id] = pr
                }
                let chans = app.bundle == slackBundle ? world.channels : []
                for (i, ch) in chans.enumerated() {
                    let id = "s:\(ch.id)"
                    let cr = Row(id: id, kind: .channel, name: ch.name, detail: ch.detail, pid: app.pid, bundle: app.bundle, chan: ch, drawer: inDrawer, treeLast: i == chans.count - 1)
                    blocks.append(.row(cr))
                    ids.append(id)
                    byID[id] = cr
                }
            }
            byID[rid] = r
            if inDrawer {
                drawer += blocks
                wn += ids
                if !never { drawerApps += 1 }
            } else {
                desk += blocks
                dn += ids
            }
        }
        var all = desk
        var allNav = dn
        if drawerOpen && !drawer.isEmpty {
            all.append(.hairline)
            all += drawer
            allNav += wn
        }
        let old = nav
        let oldHeight = height
        nav = allNav
        deskNav = dn
        drawerNav = wn
        drawerCount = drawerApps
        rowsByID = byID
        if open, let s = sel, !exists(s) { sel = fallback(s, old) }
        blocks = all
        buildFan()
        if open && height != oldHeight { onLayout?() }
    }

    private func exists(_ id: String) -> Bool {
        if nav.contains(id) { return true }
        guard rowsByID[id] == nil, let app = owner(id), nav.contains("a:" + app.bundle) else { return false }
        return columns(app).contains { $0.items.contains { $0.id == id } }
    }

    private func fallback(_ s: String, _ old: [String]) -> String? {
        if let f = fan, let c = f.columns.first(where: { $0.items.contains { $0.id == s } }), let i = c.items.firstIndex(where: { $0.id == s }) {
            for r in c.items[(i + 1)...] + c.items[..<i].reversed() where exists(r.id) { return r.id }
            let at = f.columns.firstIndex { $0.id == c.id }!
            for n in f.columns[(at + 1)...] + f.columns[..<at].reversed() {
                if let r = ([n.current] + n.items).first(where: { exists($0.id) }) { return r.id }
            }
            if nav.contains("a:" + c.header.bundle) { return "a:" + c.header.bundle }
        }
        if let i = old.firstIndex(of: s) {
            for id in old[(i + 1)...] where nav.contains(id) { return id }
            for id in old[..<i].reversed() where nav.contains(id) { return id }
        }
        return nav.first
    }

    private func initialSel(back: Bool) -> String? {
        if back { return nav.last }
        let front = world.frontPID
        return nav.first { id in
            guard let r = rowsByID[id] else { return false }
            return r.kind == .app && r.pid != front
        } ?? nav.first
    }

    func key(_ k: Key) {
        if k == .optTab || k == .optShiftTab {
            if !open { openPanel(back: k == .optShiftTab); return }
            move(k == .optTab ? 1 : -1)
            poke()
            return
        }
        guard open else { return }
        switch k {
        case .tab, .down: move(1)
        case .shiftTab, .up: move(-1)
        case .grave: toggleDrawer()
        case .right: stepColumn(1)
        case .left: stepColumn(-1)
        case .w: if let r = row(sel) { close(r) }
        case .shiftW: if let r = row(sel) { close(r.kind == .tab ? column.map { fan!.columns[$0].header } ?? r : r) }
        case .q: if let r = row(sel) { quit(r) }
        case .m: if let r = row(sel) { moveGroup(r) }
        case .n: if let r = row(sel) { neverShow(r) }
        case .p: if let r = row(sel) { pop(r) }
        case .z: undoLast()
        case .esc: closePanel()
        case .ret, .release: commit()
        default: break
        }
        if open { poke() }
    }

    private func poke() {
        hints = false
        hintTimer?.cancel()
        hintTimer = clock.after(config.hintDelay) { [weak self] in
            guard let self, self.open else { return }
            self.hints = true
        }
    }

    func openPanel(back: Bool) {
        store.reloadIfChanged()
        applyAppearance()
        open = true
        drawerOpen = false
        sel = nil
        toast = nil
        struck = []
        fresh = []
        hover = nil
        hoverIcon = nil
        hoverColumn = nil
        scrollRest = .zero
        hints = false
        shown = false
        pinned = [:]
        world.refresh()
        build()
        place()
        select(initialSel(back: back))
        showTimer?.cancel()
        showTimer = clock.after(config.showDelay) { [weak self] in
            guard let self, self.open else { return }
            self.shown = true
            self.onShow?()
        }
        poke()
    }

    func closePanel() {
        open = false
        shown = false
        hints = false
        hover = nil
        hintTimer?.cancel()
        showTimer?.cancel()
        onHide?()
        struck = []
        fresh = []
        drawerOpen = false
        build()
    }

    func commit() {
        guard let r = row(sel) else { closePanel(); return }
        closePanel()
        go(r)
    }

    private func go(_ r: Row) {
        switch r.kind {
        case .app: world.perform(.activateApp(r.pid))
        case .popped, .tab, .group: world.perform(r.tab.map { .activateTab($0) } ?? .activateApp(r.pid))
        case .window: world.perform(.activateWindow(r.pid, r.wid))
        case .channel: if let ch = r.chan { world.perform(.activateChannel(r.pid, ch)) }
        }
    }

    private func move(_ d: Int) {
        let ids = column.flatMap { fan?.columns[$0].items.map { $0.id } } ?? nav
        guard !ids.isEmpty else { return }
        toast = nil
        let i = sel.flatMap { ids.firstIndex(of: $0) } ?? (d > 0 ? -1 : ids.count)
        select(ids[((i + d) % ids.count + ids.count) % ids.count])
    }

    private func stepColumn(_ d: Int) {
        guard let f = fan else { return }
        let to = (column ?? -1) + d
        guard to < f.columns.count, column != nil || d > 0 else { return }
        toast = nil
        select(to < 0 ? "a:" + f.columns[0].header.bundle : f.columns[to].current.id)
    }

    private func toggleDrawer() {
        toast = nil
        let wasInDrawer = sel.flatMap { owner($0) }.map { drawerNav.contains("a:" + $0.bundle) } ?? false
        drawerOpen.toggle()
        build()
        if drawerOpen {
            if let f = drawerNav.first { select(f) }
        } else if wasInDrawer {
            select(initialSel(back: false))
        }
    }

    func actions(_ r: Row) -> [(String, String)] {
        switch r.kind {
        case .app:
            var a: [(String, String)] = []
            if !(world.apps.first { $0.pid == r.pid }?.windows.isEmpty ?? true) { a.append(("W", "Close window")) }
            a.append(("Q", "Quit"))
            a.append(("M", r.drawer ? "To Desk" : "To Drawer"))
            a.append(("N", "Never show"))
            return a
        case .popped: return [("W", "Close tab"), ("P", "Fold back")]
        case .tab: return [("W", "Close tab"), ("⇧W", "Close window"), ("P", r.marked ? "Fold back" : "Pop out")]
        case .window: return [("W", "Close window")]
        case .channel, .group: return []
        }
    }

    var footer: Footer {
        if let t = toast { return .toast(t) }
        if hints, let r = row(sel), !actions(r).isEmpty { return .hints(actions(r)) }
        if let i = column, let f = fan {
            let back = i == 0 ? "← Back to apps" : "← Window \(i)"
            return .info(i + 1 < f.columns.count ? back + "   → Window \(i + 2)" : back, "`", drawerOpen ? "Close" : "Drawer")
        }
        if drawerOpen { return .info("Drawer open", "`", "Close") }
        return .info(drawerCount > 0 ? "\(drawerCount) more running" : "Nothing else running", "`", "Drawer")
    }

    private func short(_ s: String) -> String {
        s.count > 20 ? String(s.prefix(18)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    func close(_ r: Row) {
        switch r.kind {
        case .app:
            guard let app = world.apps.first(where: { $0.pid == r.pid }),
                  let w = app.windows.first(where: { !$0.minimized }) ?? app.windows.first else { return }
            world.perform(.closeWindow(r.pid, w.id))
            toast = Toast(icon: "xmark.circle.fill", text: "Closed " + short(w.title.isEmpty ? r.name : w.title), undo: false)
        case .popped, .tab:
            guard let t = r.tab else { return }
            world.perform(.closeTab(t))
            toast = Toast(icon: "xmark.circle.fill", text: "Closed " + short(t.title), undo: false)
        case .window:
            world.perform(.closeWindow(r.pid, r.wid))
            toast = Toast(icon: "xmark.circle.fill", text: "Closed " + short(r.name), undo: false)
        case .group:
            guard let t = r.tab else { return }
            let n = world.tabs.filter { $0.window == t.window }.count
            world.perform(.closeTabWindow(t.window))
            toast = Toast(icon: "xmark.circle.fill", text: "Closed window, \(n) \(n == 1 ? "tab" : "tabs")", undo: false)
        case .channel: break
        }
        build()
    }

    func quit(_ r: Row) {
        guard r.kind == .app else { return }
        world.perform(.quit(r.pid))
        toast = Toast(icon: "power.circle.fill", text: "Quit " + r.name, undo: false)
        build()
    }

    private func change(_ f: (inout Config) -> Void) {
        undo.append((store.config, sel))
        f(&store.config)
        store.save()
    }

    func moveGroup(_ r: Row) {
        guard r.kind == .app, !r.struck else { return }
        let to: Group = r.drawer ? .desk : .drawer
        change { $0.setGroup(r.bundle, to) }
        if to == .drawer { drawerOpen = true }
        sel = r.id
        toast = Toast(icon: to == .drawer ? "arrow.down.circle.fill" : "arrow.up.circle.fill",
                      text: "\(r.name) moved to \(to == .drawer ? "Drawer" : "Desk")")
        build()
    }

    func neverShow(_ r: Row) {
        guard r.kind == .app, !r.struck else { return }
        struck.insert(r.id)
        change { $0.never.append(r.bundle) }
        toast = Toast(icon: "eye.slash.circle.fill", text: "\(r.name) won't appear", sub: "app = \(r.bundle)", mono: true)
        build()
    }

    func pop(_ r: Row) {
        guard let t = r.tab else { return }
        let matching = config.rules(matching: t.url)
        if !matching.isEmpty {
            change { $0.popOut.removeAll { matching.contains($0) } }
            if r.kind == .popped { sel = "a:" + r.bundle }
            toast = Toast(icon: "arrow.uturn.left.circle.fill", text: "\(short(t.title)) folded back", sub: "removed " + matching.joined(separator: ", "))
            build()
            return
        }
        let rule = t.host + "/*"
        change { $0.popOut.append(rule) }
        let id = "t:\(t.id)"
        fresh.insert(id)
        sel = id
        toast = Toast(icon: "checkmark.circle.fill", text: "\(short(t.title)) popped out", sub: "matches " + rule)
        build()
    }

    func undoLast() {
        guard let (cfg, s) = undo.popLast() else { return }
        store.config = cfg
        store.save()
        struck = struck.filter { id in cfg.never.contains(String(id.dropFirst(2))) }
        toast = nil
        build()
        if let s, exists(s) { select(s) }
    }

    func setHover(_ id: String?, _ on: Bool) {
        if on { hover = id } else if hover == id { hover = nil }
    }

    func click(_ id: String) {
        guard open, let r = row(id), r.selectable else { return }
        closePanel()
        go(r)
    }

    func iconAction(_ id: String, _ action: String) {
        guard open, let r = row(id) else { return }
        switch action {
        case "move": moveGroup(r)
        case "never": neverShow(r)
        case "close": close(r)
        case "pop": pop(r)
        case "quit": quit(r)
        default: break
        }
        poke()
    }

    func footerText() -> String {
        switch footer {
        case .info(let l, let k, let r): return "\(l) | \(k) \(r)"
        case .hints(let a): return a.map { "\($0.0) \($0.1)" }.joined(separator: "  ")
        case .toast(let t): return "\(t.text)\(t.sub.isEmpty ? "" : " · " + t.sub)\(t.undo ? " | Z Undo" : "")"
        }
    }

    func stateJSON(extra: [String: Any]) -> String {
        var rows: [[String: Any]] = []
        for b in blocks {
            switch b {
            case .row(let r):
                rows.append(["id": r.id, "kind": r.kind.rawValue, "name": r.name, "detail": r.detail, "count": r.count,
                             "drawer": r.drawer, "struck": r.struck, "fresh": r.fresh, "selected": r.id == sel])
            case .hairline: rows.append(["id": "hairline", "kind": "hairline"])
            }
        }
        var columns: [[String: Any]] = []
        for (i, c) in (fan?.columns ?? []).enumerated() {
            columns.append(["id": c.id, "header": c.header.id, "name": c.header.name, "detail": c.header.detail, "count": c.header.count,
                            "visible": fan!.shown.indices.contains(i), "above": c.above, "below": c.below, "items": c.items.map { $0.id },
                            "rows": c.rows.map { $0.id }, "active": c.items.filter { $0.tab?.active == true }.map { $0.id },
                            "marked": c.items.filter { $0.marked }.map { $0.id }])
        }
        var d: [String: Any] = [
            "open": open, "shown": shown, "drawerOpen": drawerOpen, "sel": sel ?? NSNull(), "hints": hints,
            "hover": hover ?? NSNull(), "columns": columns, "column": column ?? NSNull(),
            "fan": fan.map { ["pid": Int($0.pid), "x": origin.x + panelWidth + fanGap, "width": $0.width, "height": $0.height, "columnWidth": $0.columnWidth, "before": $0.before, "after": $0.after] as [String: Any] } ?? NSNull(),
            "origin": [origin.x, origin.y], "area": [area.minX, area.minY, area.maxX, area.maxY],
            "rows": rows, "nav": nav,
            "height": height, "drawerCount": drawerCount, "footer": footerText(),
            "toast": toast.map { ["icon": $0.icon, "text": $0.text, "sub": $0.sub, "undo": $0.undo] } ?? NSNull(),
            "log": world.log, "undo": undo.count, "dark": dark,
            "config": ["desk": config.desk, "drawer": config.drawer, "never": config.never, "popOut": config.popOut],
        ]
        for (k, v) in extra { d[k] = v }
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
