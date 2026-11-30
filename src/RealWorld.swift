import Cocoa
import ApplicationServices

func attr<T>(_ e: AXUIElement, _ a: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? T : nil
}

final class RealWorld: World {
    var apps: [AppEntry] = []
    var tabs: [Tab] = []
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

    private func running() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated }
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

    private static let tabScript = """
    tell application id "com.google.Chrome"
      with timeout of 2 seconds
        set r to {}
        repeat with w in windows
          set end of r to {id of w, active tab index of w, id of tabs of w, title of tabs of w, URL of tabs of w}
        end repeat
        return r
      end timeout
    end tell
    """
    private var compiled: NSAppleScript?

    private func chromeRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundle).isEmpty
    }

    func readTabs() {
        guard chromeRunning() else {
            if !tabs.isEmpty { tabs = []; onChange?() }
            return
        }
        if chromeBusy { chromeAgain = true; return }
        chromeBusy = true
        asq.async {
            if self.compiled == nil { self.compiled = NSAppleScript(source: RealWorld.tabScript) }
            var err: NSDictionary?
            let d = self.compiled!.executeAndReturnError(&err)
            var out: [Tab] = []
            if err == nil {
                for i in stride(from: 1, through: d.numberOfItems, by: 1) {
                    guard let w = d.atIndex(i), w.numberOfItems >= 5 else { continue }
                    let wid = Int(w.atIndex(1)!.int32Value)
                    let active = Int(w.atIndex(2)!.int32Value)
                    let ids = w.atIndex(3)!, titles = w.atIndex(4)!, urls = w.atIndex(5)!
                    for j in stride(from: 1, through: ids.numberOfItems, by: 1) {
                        out.append(Tab(window: wid, id: Int(ids.atIndex(j)!.int32Value),
                                       title: titles.atIndex(j)?.stringValue ?? "",
                                       url: urls.atIndex(j)?.stringValue ?? "", active: j == active))
                    }
                }
            }
            let msg = err.map { "\($0[NSAppleScript.errorNumber] ?? "") \($0[NSAppleScript.errorMessage] ?? "")" } ?? ""
            DispatchQueue.main.async {
                self.chromeBusy = false
                self.tabError = msg
                if err == nil { self.tabs = out }
                self.onChange?()
                if self.chromeAgain { self.chromeAgain = false; self.readTabs() }
            }
        }
    }

    private func script(_ src: String) {
        var err: NSDictionary?
        _ = NSAppleScript(source: src)?.executeAndReturnError(&err)
        if let err { FileHandle.standardError.write("switcher: applescript \(err)\n".data(using: .utf8)!) }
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

    func perform(_ a: Act) {
        log.append(a.text)
        if dry { return }
        switch a {
        case .activateApp(let p):
            let ws = wins[p] ?? []
            focus(p, ws.first { !$0.minimized } ?? ws.first)
        case .activateWindow(let p, let w):
            focus(p, wins[p]?.first { $0.id == w })
        case .activateTab(let t):
            if let c = NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundle).first { bump(c.processIdentifier); rebuild() }
            for i in tabs.indices where tabs[i].window == t.window { tabs[i].active = tabs[i].id == t.id }
            asq.async {
                self.script("""
                tell application id "com.google.Chrome"
                  set w to window id \(t.window)
                  set i to 0
                  repeat with x in tabs of w
                    set i to i + 1
                    if (id of x as text) is "\(t.id)" then exit repeat
                  end repeat
                  set active tab index of w to i
                  set index of w to 1
                end tell
                """)
                DispatchQueue.main.async {
                    guard let c = NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundle).first else { return }
                    var psn = ProcessSerialNumber()
                    _ = GetProcessForPID(c.processIdentifier, &psn)
                    _ = _SLPSSetFrontProcessWithOptions(&psn, 0, 0x200)
                    c.activate()
                    self.readTabs()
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
            tabs.removeAll { $0.window == t.window && $0.id == t.id }
            onChange?()
            asq.async {
                self.script("""
                tell application id "com.google.Chrome"
                  repeat with x in tabs of window id \(t.window)
                    if (id of x as text) is "\(t.id)" then
                      close x
                      exit repeat
                    end if
                  end repeat
                end tell
                """)
                DispatchQueue.main.async { self.readTabs() }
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
