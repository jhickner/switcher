import Cocoa
import ApplicationServices
import ScriptingBridge

func procArgs(_ pid: Int32) -> String {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
    return String(decoding: buf.prefix(size).map { $0 == 0 ? 32 : $0 }, as: UTF8.self)
}

func automationChrome(_ a: NSRunningApplication) -> Bool {
    guard a.bundleIdentifier == chromeBundle else { return false }
    let args = procArgs(a.processIdentifier)
    return args.contains("--remote-debugging") || args.contains("--user-data-dir") || args.contains("--headless")
}

func userChrome() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundle).first { !$0.isTerminated && !automationChrome($0) }
}

func sbText(_ v: Any?) -> String {
    switch v {
    case let s as String: return s
    case let n as NSNumber: return n.stringValue
    default: return ""
    }
}

func attr<T>(_ e: AXUIElement, _ a: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? T : nil
}

final class RealWorld: World {
    var apps: [AppEntry] = []
    var tabs: [Tab] = []
    var channels: [Chan] = []
    var slackError = ""
    let slack = SlackReader()
    private let slq = DispatchQueue(label: "switcher.slack", qos: .userInitiated)
    private var slackBusy = false
    var onChange: (() -> Void)?
    var log: [String] = []
    var dry = false
    var tabError = ""
    let icons = IconCache()

    private var mru: [Int32] = []
    private var wins: [Int32: [Win]] = [:]
    private var ax: [UInt32: AXUIElement] = [:]
    private let axq = DispatchQueue(label: "switcher.ax", qos: .userInitiated)
    private let asq = DispatchQueue(label: "switcher.as", qos: .userInitiated)
    private var chromeBusy = false
    private var chromeAgain = false
    private var closing: [Int: Date] = [:]
    private var landing: (tab: Tab, until: Date)?
    private var axBusy = false
    private var favs: [String: NSImage] = [:]
    private var favPending: Set<String> = []
    private lazy var favDir: String = {
        let d = NSHomeDirectory() + "/Library/Caches/switcher/favicons"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }()

    var frontPID: Int32 { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }

    init() {
        let on = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in on where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let p = w[kCGWindowOwnerPID as String] as? Int32, !mru.contains(p) { mru.append(p) }
        }
        bump(frontPID)
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.bump(a.processIdentifier)
            self.rebuild()
            self.readWindows([a.processIdentifier])
        }
        nc.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.readWindows([a.processIdentifier])
            if a.bundleIdentifier == chromeBundle { self.readTabs() }
            if a.bundleIdentifier == slackBundle { self.readSlack() }
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, let l = self.landing else { return }
            self.landing = nil
            if l.until > Date() { self.raise(l.tab) }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.rebuild()
                self.onChange?()
            }
        }
        rebuild()
    }

    private func bump(_ pid: Int32) {
        mru.removeAll { $0 == pid }
        mru.insert(pid, at: 0)
    }

    private var automation: [Int32: Bool] = [:]

    private func running() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { a in
            guard a.activationPolicy == .regular, a.processIdentifier != getpid(), !a.isTerminated else { return false }
            if a.bundleIdentifier != chromeBundle { return true }
            if let v = automation[a.processIdentifier] { return !v }
            let v = automationChrome(a)
            automation[a.processIdentifier] = v
            return !v
        }
    }

    private func rebuild() {
        let run = running()
        for a in run where !mru.contains(a.processIdentifier) { mru.append(a.processIdentifier) }
        let alive = Set(run.map { $0.processIdentifier })
        mru.removeAll { !alive.contains($0) }
        let byPid = Dictionary(run.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        apps = mru.compactMap { p in
            guard let a = byPid[p] else { return nil }
            return AppEntry(pid: p, bundle: a.bundleIdentifier ?? "pid.\(p)", name: (a.localizedName ?? "?").replacingOccurrences(of: "\u{200E}", with: ""), windows: wins[p] ?? [], hidden: a.isHidden)
        }
    }

    private func cgFallback() {
        let on = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var got: [Int32: [Win]] = [:]
        for w in on where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let p = w[kCGWindowOwnerPID as String] as? Int32, let id = w[kCGWindowNumber as String] as? UInt32,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat], (b["Width"] ?? 0) > 120, (b["Height"] ?? 0) > 80 else { continue }
            got[p, default: []].append(Win(id: id, title: w[kCGWindowName as String] as? String ?? ""))
        }
        wins = got
    }

    func refresh() {
        if !AXIsProcessTrusted() { cgFallback() }
        rebuild()
        onChange?()
        readWindows(apps.map { $0.pid })
        readTabs()
        readSlack()
    }

    private func slackApp() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: slackBundle).first { !$0.isTerminated }
    }

    func readSlack() {
        guard AXIsProcessTrusted(), let s = slackApp() else {
            if !channels.isEmpty { channels = []; onChange?() }
            return
        }
        if slackBusy { return }
        slackBusy = true
        let p = s.processIdentifier
        slq.async {
            let got = self.slack.read(p)
            DispatchQueue.main.async {
                self.slackBusy = false
                self.slackError = got == nil ? "slack sidebar not found" : ""
                if let got, got != self.channels { self.channels = got; self.onChange?() }
            }
        }
    }

    private static func read(_ pid: Int32) -> [(Win, AXUIElement)] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let list: [AXUIElement] = attr(app, kAXWindowsAttribute) else { return [] }
        var out: [(Win, AXUIElement)] = []
        for w in list {
            let sub: String? = attr(w, kAXSubroleAttribute)
            guard sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole else { continue }
            var id: CGWindowID = 0
            _ = _AXUIElementGetWindow(w, &id)
            if id == 0 { continue }
            let title: String = attr(w, kAXTitleAttribute) ?? ""
            let mini: Bool = attr(w, kAXMinimizedAttribute) ?? false
            out.append((Win(id: id, title: title, minimized: mini), w))
        }
        if let f: AXUIElement = attr(app, kAXFocusedWindowAttribute) {
            var id: CGWindowID = 0
            _ = _AXUIElementGetWindow(f, &id)
            if let i = out.firstIndex(where: { $0.0.id == id }), i > 0 { out.insert(out.remove(at: i), at: 0) }
        }
        return out
    }

    private func readWindows(_ pids: [Int32]) {
        guard AXIsProcessTrusted(), !pids.isEmpty else { return }
        axq.async {
            var got = [[(Win, AXUIElement)]](repeating: [], count: pids.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: pids.count) { i in
                let r = RealWorld.read(pids[i])
                lock.lock(); got[i] = r; lock.unlock()
            }
            DispatchQueue.main.async {
                for (i, p) in pids.enumerated() {
                    self.wins[p] = got[i].map { $0.0 }
                    for (w, e) in got[i] { self.ax[w.id] = e }
                }
                self.rebuild()
                self.onChange?()
            }
        }
    }

    private func chromeApp() -> SBApplication? {
        guard let c = userChrome(), let app = SBApplication(processIdentifier: c.processIdentifier) else { return nil }
        app.timeout = 120
        return app
    }

    private func chromeRunning() -> Bool { userChrome() != nil }

    private static func ints(_ v: Any?) -> [Int] { (v as? [Any] ?? []).map { Int(sbText($0)) ?? 0 } }

    private static func readChrome(_ app: SBApplication) -> [Tab]? {
        guard let ws = app.value(forKey: "windows") as? SBElementArray else { return nil }
        let wids = ints(ws.value(forKey: "id"))
        let actives = ints(ws.value(forKey: "activeTabIndex"))
        let minis = (ws.value(forKey: "minimized") as? [Any] ?? []).map { ($0 as? NSNumber)?.boolValue ?? false }
        guard wids.count == ws.count else { return nil }
        var out: [Tab] = []
        for (i, w) in ws.enumerated() {
            guard let ts = (w as AnyObject).value(forKey: "tabs") as? SBElementArray else { continue }
            let ids = ints(ts.value(forKey: "id"))
            let titles = ts.value(forKey: "title") as? [Any] ?? []
            let urls = ts.value(forKey: "URL") as? [Any] ?? []
            let active = i < actives.count ? actives[i] : 0
            for j in ids.indices {
                out.append(Tab(window: wids[i], id: ids[j], title: sbText(j < titles.count ? titles[j] : nil),
                               url: sbText(j < urls.count ? urls[j] : nil), active: j + 1 == active, minimized: i < minis.count && minis[i]))
            }
        }
        return out
    }

    private static func findTab(_ app: SBApplication, _ t: Tab) -> (SBObject, SBObject, Int)? {
        guard let ws = app.value(forKey: "windows") as? SBElementArray,
              let w = ws.object(withID: t.window) as? SBObject,
              let ts = w.value(forKey: "tabs") as? SBElementArray else { return nil }
        guard let j = ints(ts.value(forKey: "id")).firstIndex(of: t.id), let tab = ts.object(at: j) as? SBObject else { return nil }
        return (w, tab, j + 1)
    }

    func readTabs() {
        guard chromeRunning() else {
            if !tabs.isEmpty { tabs = []; onChange?() }
            return
        }
        if chromeBusy { chromeAgain = true; return }
        chromeBusy = true
        asq.async {
            var msg = ""
            var out: [Tab]? = nil
            if let app = self.chromeApp() {
                let err = ErrorBox()
                app.delegate = err
                out = RealWorld.readChrome(app)
                if let e = err.last { msg = e; out = nil }
                else if out == nil { msg = "chrome read failed" }
            }
            DispatchQueue.main.async {
                self.chromeBusy = false
                self.tabError = msg
                self.closing = self.closing.filter { $0.value > Date() }
                if let out { self.tabs = out.filter { self.closing[$0.id] == nil } }
                self.onChange?()
                if self.chromeAgain { self.chromeAgain = false; self.readTabs() }
            }
        }
    }

    private func focus(_ pid: Int32, _ win: Win?) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        bump(pid)
        rebuild()
        if app.isHidden { app.unhide() }
        guard let win, let e = ax[win.id] else {
            if let url = app.bundleURL {
                let c = NSWorkspace.OpenConfiguration()
                c.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: c)
            } else {
                app.activate()
            }
            return
        }
        if win.minimized { AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        var psn = ProcessSerialNumber()
        _ = GetProcessForPID(pid, &psn)
        _ = _SLPSSetFrontProcessWithOptions(&psn, win.id, 0x200)
        makeKey(&psn, win.id)
        AXUIElementPerformAction(e, kAXRaiseAction as CFString)
    }

    private func raise(_ t: Tab) {
        asq.async {
            if let app = self.chromeApp(), let (w, _, i) = RealWorld.findTab(app, t) {
                if t.minimized == true { w.setValue(false, forKey: "minimized") }
                w.setValue(i, forKey: "activeTabIndex")
                w.setValue(1, forKey: "index")
            }
            DispatchQueue.main.async {
                guard let c = userChrome() else { return }
                var psn = ProcessSerialNumber()
                _ = GetProcessForPID(c.processIdentifier, &psn)
                _ = _SLPSSetFrontProcessWithOptions(&psn, 0, 0x200)
                c.activate()
                self.readTabs()
            }
        }
    }

    func perform(_ a: Act) {
        log.append(a.text)
        if dry { return }
        landing = nil
        switch a {
        case .activateApp(let p):
            let ws = wins[p] ?? []
            focus(p, ws.first { !$0.minimized } ?? ws.first)
        case .activateWindow(let p, let w):
            focus(p, wins[p]?.first { $0.id == w })
        case .activateTab(let t):
            if let c = userChrome() { bump(c.processIdentifier); rebuild() }
            for i in tabs.indices where tabs[i].window == t.window { tabs[i].active = tabs[i].id == t.id }
            landing = (t, Date().addingTimeInterval(2))
            raise(t)
        case .activateChannel(let p, let c):
            channels.removeAll { $0.id == c.id }
            slq.async {
                _ = self.slack.press(p, c.id)
                DispatchQueue.main.async {
                    let ws = self.wins[p] ?? []
                    self.focus(p, ws.first { !$0.minimized } ?? ws.first)
                    self.onChange?()
                }
            }
        case .closeWindow(let p, let w):
            wins[p]?.removeAll { $0.id == w }
            rebuild()
            onChange?()
            if let e = ax[w] {
                axq.async {
                    if let b: AXUIElement = attr(e, kAXCloseButtonAttribute) { AXUIElementPerformAction(b, kAXPressAction as CFString) }
                    DispatchQueue.main.async { self.readWindows([p]) }
                }
            }
        case .closeTab(let t):
            closing[t.id] = Date().addingTimeInterval(2)
            tabs.removeAll { $0.window == t.window && $0.id == t.id }
            onChange?()
            asq.async {
                if let app = self.chromeApp(), let (_, tab, _) = RealWorld.findTab(app, t) {
                    _ = tab.perform(NSSelectorFromString("close"))
                }
                DispatchQueue.main.async { self.readTabs() }
            }
        case .closeTabWindow(let w):
            for t in tabs where t.window == w { closing[t.id] = Date().addingTimeInterval(2) }
            tabs.removeAll { $0.window == w }
            onChange?()
            asq.async {
                if let app = self.chromeApp(), let ws = app.value(forKey: "windows") as? SBElementArray, let win = ws.object(withID: w) as? SBObject {
                    _ = win.perform(NSSelectorFromString("close"))
                }
                DispatchQueue.main.async {
                    self.readTabs()
                    if let c = userChrome() { self.readWindows([c.processIdentifier]) }
                }
            }
        case .quit(let p):
            NSRunningApplication(processIdentifier: p)?.terminate()
        }
    }

    func icon(_ bundle: String) -> NSImage? { icons.app(bundle) }

    func favicon(_ host: String) -> NSImage? {
        if let i = favs[host] { return i }
        if host.isEmpty || favPending.contains(host) { return nil }
        let file = favDir + "/" + host.replacingOccurrences(of: "/", with: "_") + ".png"
        if let i = NSImage(contentsOfFile: file) { favs[host] = i; return i }
        if host.hasPrefix("localhost") || host.hasPrefix("127.") || !host.contains(".") { return nil }
        favPending.insert(host)
        guard let url = URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64") else { return nil }
        URLSession.shared.dataTask(with: url) { data, resp, _ in
            guard let data, (resp as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data) else { return }
            try? data.write(to: URL(fileURLWithPath: file))
            DispatchQueue.main.async {
                self.favs[host] = img
                self.favPending.remove(host)
                self.onChange?()
            }
        }.resume()
        return nil
    }
}

final class ErrorBox: NSObject, SBApplicationDelegate {
    var last: String?
    func eventDidFail(_ event: UnsafePointer<AppleEvent>, withError error: Error) -> Any? {
        last = "\((error as NSError).code) \(error.localizedDescription)"
        return nil
    }
}
