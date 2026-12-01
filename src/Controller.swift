import Cocoa
import SwiftUI

enum Key: String, CaseIterable {
    case optTab = "opt-tab", optShiftTab = "opt-shift-tab", tab, shiftTab = "shift-tab"
    case up, down, left, right, grave, w, q, m, n, p, z, esc, ret = "return", release
}

enum Kind: String { case app, popped, header, tab, window, channel, more }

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

    var selectable: Bool { kind != .more && !struck }
    var height: CGFloat {
        switch kind {
        case .app, .header: return drawer ? 26 : 28
        case .popped, .tab, .window, .channel: return 24
        case .more: return 20
        }
    }
}

enum Block: Identifiable {
    case row(Row)
    case hairline
    case box([Row], Int)

    var id: String {
        switch self {
        case .row(let r): return r.id
        case .hairline: return "hairline"
        case .box: return "box"
        }
    }

    var height: CGFloat {
        switch self {
        case .row(let r): return r.height
        case .hairline: return 9
        case .box(let rows, let more):
            return 8 + rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) + (more > 0 ? 21 : 0)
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

let maxListing = 8
let panelWidth: CGFloat = 344

final class Controller: ObservableObject {
    @Published var blocks: [Block] = []
    @Published var sel: String?
    @Published var hover: String?
    @Published var hints = false
    @Published var toast: Toast?
    @Published var drawerOpen = false
    @Published var expanded: Int32?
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

    func row(_ id: String?) -> Row? { id.flatMap { rowsByID[$0] } }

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
            if expanded == app.pid && !never {
                r.kind = .header
                r.count = ""
                var items: [Row]
                if chrome {
                    r.detail = "\(tabs.count) tabs"
                    let rest = tabs.filter { cfg.rules(matching: $0.url).isEmpty }
                    items = popped.map { t in
                        Row(id: "l:\(t.id)", kind: .tab, name: t.title, detail: t.host, pid: app.pid, bundle: app.bundle, tab: t, drawer: inDrawer, marked: true, host: t.host)
                    } + rest.map { t in
                        Row(id: "l:\(t.id)", kind: .tab, name: t.title, detail: t.host, pid: app.pid, bundle: app.bundle, tab: t, drawer: inDrawer, host: t.host)
                    }
                } else {
                    r.detail = "\(app.windows.count) windows"
                    items = app.windows.map { w in
                        Row(id: "w:\(w.id)", kind: .window, name: w.title.isEmpty ? app.name : w.title, detail: w.minimized ? "minimized" : "", pid: app.pid, bundle: app.bundle, wid: w.id, drawer: inDrawer)
                    }
                }
                ids = [rid] + items.map { $0.id }
                for it in items { byID[it.id] = it }
                var visible = items
                var more = 0
                if items.count > maxListing {
                    let si = items.firstIndex { $0.id == sel } ?? 0
                    let start = max(0, min(si - 3, items.count - maxListing))
                    visible = Array(items[start..<(start + maxListing)])
                    more = items.count - maxListing
                }
                blocks = [.row(r), .box(visible, more)]
            } else {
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
        blocks = all
        nav = allNav
        deskNav = dn
        drawerNav = wn
        drawerCount = drawerApps
        rowsByID = byID
        if open, let s = sel, !nav.contains(s) { sel = fallback(s, old) }
        if open && height != oldHeight { onLayout?() }
    }

    private func fallback(_ s: String, _ old: [String]) -> String? {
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
        case .right: expand()
        case .left: collapse()
        case .w: if let r = row(sel) { close(r) }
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
        expanded = nil
        toast = nil
        struck = []
        fresh = []
        hover = nil
        hints = false
        shown = false
        pinned = [:]
        world.refresh()
        build()
        sel = initialSel(back: back)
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
        expanded = nil
        drawerOpen = false
        build()
    }

    func commit() {
        guard let r = row(sel) else { closePanel(); return }
        closePanel()
        switch r.kind {
        case .app, .header: world.perform(.activateApp(r.pid))
        case .popped, .tab: if let t = r.tab { world.perform(.activateTab(t)) }
        case .window: world.perform(.activateWindow(r.pid, r.wid))
        case .channel: if let ch = r.chan { world.perform(.activateChannel(r.pid, ch)) }
        case .more: break
        }
    }

    private func move(_ d: Int) {
        guard !nav.isEmpty else { return }
        toast = nil
        let i = sel.flatMap { nav.firstIndex(of: $0) } ?? (d > 0 ? -1 : nav.count)
        sel = nav[((i + d) % nav.count + nav.count) % nav.count]
        if expanded != nil { build() }
    }

    private func toggleDrawer() {
        toast = nil
        let wasInDrawer = sel.map { drawerNav.contains($0) } ?? false
        drawerOpen.toggle()
        build()
        if drawerOpen {
            if let f = drawerNav.first { sel = f }
        } else if wasInDrawer {
            sel = initialSel(back: false)
        }
    }

    private func expand() {
        guard let r = row(sel), r.kind == .app, !r.struck else { return }
        let app = world.apps.first { $0.pid == r.pid }
        let can = r.bundle == chromeBundle ? !world.tabs.isEmpty : (app?.windows.count ?? 0) > 1
        guard can else { return }
        toast = nil
        expanded = r.pid
        build()
        if let i = nav.firstIndex(of: r.id), i + 1 < nav.count { sel = nav[i + 1] }
        build()
    }

    private func collapse() {
        guard let e = expanded, let app = world.apps.first(where: { $0.pid == e }) else { return }
        toast = nil
        expanded = nil
        sel = "a:" + app.bundle
        build()
    }

    func actions(_ r: Row) -> [(String, String)] {
        switch r.kind {
        case .app, .header:
            var a: [(String, String)] = []
            if !(world.apps.first { $0.pid == r.pid }?.windows.isEmpty ?? true) { a.append(("W", "Close window")) }
            a.append(("Q", "Quit"))
            a.append(("M", r.drawer ? "To Desk" : "To Drawer"))
            a.append(("N", "Never show"))
            return a
        case .popped: return [("W", "Close tab"), ("P", "Fold back")]
        case .tab: return [("W", "Close tab"), ("P", r.marked ? "Fold back" : "Pop out")]
        case .window: return [("W", "Close window")]
        case .channel, .more: return []
        }
    }

    var footer: Footer {
        if let t = toast { return .toast(t) }
        if hints, let r = row(sel), !actions(r).isEmpty { return .hints(actions(r)) }
        if expanded != nil { return .info("← back to apps", "`", drawerOpen ? "Close" : "Drawer") }
        if drawerOpen { return .info("Drawer open", "`", "Close") }
        return .info(drawerCount > 0 ? "\(drawerCount) more running" : "Nothing else running", "`", "Drawer")
    }

    private func short(_ s: String) -> String {
        s.count > 20 ? String(s.prefix(18)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    func close(_ r: Row) {
        switch r.kind {
        case .app, .header:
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
        case .channel, .more: break
        }
        build()
    }

    func quit(_ r: Row) {
        guard r.kind == .app || r.kind == .header else { return }
        if expanded == r.pid { expanded = nil }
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
        guard r.kind == .app || r.kind == .header, !r.struck else { return }
        let to: Group = r.drawer ? .desk : .drawer
        if expanded == r.pid { expanded = nil }
        change { $0.setGroup(r.bundle, to) }
        if to == .drawer { drawerOpen = true }
        sel = r.id
        toast = Toast(icon: to == .drawer ? "arrow.down.circle.fill" : "arrow.up.circle.fill",
                      text: "\(r.name) moved to \(to == .drawer ? "Drawer" : "Desk")")
        build()
    }

    func neverShow(_ r: Row) {
        guard r.kind == .app || r.kind == .header, !r.struck else { return }
        if expanded == r.pid { expanded = nil }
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
        expanded = nil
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
        if let s, nav.contains(s) { sel = s }
        if expanded != nil { build() }
    }

    func setHover(_ id: String?, _ on: Bool) {
        if on { hover = id } else if hover == id { hover = nil }
    }

    func click(_ id: String) {
        guard open, let r = row(id), r.selectable else { return }
        sel = id
        commit()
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
        func add(_ r: Row, _ inBox: Bool) {
            rows.append(["id": r.id, "kind": r.kind.rawValue, "name": r.name, "detail": r.detail, "count": r.count,
                         "drawer": r.drawer, "struck": r.struck, "fresh": r.fresh, "marked": r.marked, "inBox": inBox,
                         "selected": r.id == sel])
        }
        var moreTabs = 0
        for b in blocks {
            switch b {
            case .row(let r): add(r, false)
            case .box(let rs, let more): rs.forEach { add($0, true) }; moreTabs = more
            case .hairline: rows.append(["id": "hairline", "kind": "hairline"])
            }
        }
        var d: [String: Any] = [
            "open": open, "shown": shown, "drawerOpen": drawerOpen, "sel": sel ?? NSNull(), "hints": hints,
            "hover": hover ?? NSNull(), "expanded": expanded.map { Int($0) } ?? NSNull(), "rows": rows, "nav": nav,
            "height": height, "drawerCount": drawerCount, "footer": footerText(), "moreTabs": moreTabs,
            "toast": toast.map { ["icon": $0.icon, "text": $0.text, "sub": $0.sub, "undo": $0.undo] } ?? NSNull(),
            "log": world.log, "undo": undo.count, "dark": dark,
            "config": ["desk": config.desk, "drawer": config.drawer, "never": config.never, "popOut": config.popOut],
        ]
        for (k, v) in extra { d[k] = v }
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
