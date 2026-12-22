import Cocoa
import CoreText

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: switcher [options]
       switcher ctl COMMAND...

A compact ⌥Tab (or ⌘Tab) app switcher.

Keys while ⌥ (or ⌘) is held:
  Tab / ⇧Tab, ↑ / ↓   move            `   open or close the Drawer
  Selecting Chrome, or an app with several windows, fans its windows out to
  the right, one column per Chrome window; popped-out tabs show only
  under Chrome in the list
  →  into the first column, then to the next one
  ←  to the previous column, or back to apps
  Scroll wheel   scroll the tabs of the window under the pointer; sideways
                 scrolls the columns when they don't all fit
  W  close window, with its popped-out tabs; on a popped-out tab, just that tab
  X  close tab; on an app or window row, its window
  Q  quit app                M  move between Desk and Drawer
  N  never show the app      P  move a tab from its column to the list, or back
  Z  undo the last M, N or P                   Esc  cancel     release ⌥  switch

Config: ~/.config/switcher/config.json (reloaded on each open)
  desk, drawer   bundle ids pinned to each group; other apps go to the Desk
                 when they have windows and to the Drawer when they don't
  never          bundle ids never shown
  popOut         Chrome tab rules matched against the URL without its scheme,
                 e.g. "mail.google.com/*", "linear.app/*"
  hintDelay      seconds before key hints appear (0.7)
  showDelay      seconds before the panel appears, so a quick ⌥Tab just flips (0.06)
  appearance     "system" (default) follows the macOS Light/Dark/Auto setting
                 live; "light" or "dark" pins one
  activation     "option" for ⌥Tab (default) or "command" for ⌘Tab, which
                 takes over from the macOS app switcher

Options:
  --config PATH   config file
  --socket PATH   control socket (default ~/Library/Caches/switcher/ctl.sock)
  --pilot         fake world, manual clock, no key tap (for the pilot)
  --dry           real world, but record switches and closes instead of doing them
  --no-tap        don't capture the activation keys
  -h, --help      this help

ctl commands:
  ping | state | key NAME... | hover ID [ACTION] | click ID | icon ID ACTION | scroll COLUMN|columns N
  event down|up|flags KEYCODE [cmd,opt,shift,ctrl,repeat]  run a synthetic key event through the tap
  shot PATH [bare] | clock +MS | clock settle | reset FIXTURE | refresh | reload | quit
  key names: \(Key.allCases.map { $0.rawValue }.joined(separator: " "))
"""

var args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

if flag("-h") || flag("--help") { print(usage); exit(0) }

let home = NSHomeDirectory()
let socketPath = opt("--socket") ?? home + "/Library/Caches/switcher/ctl.sock"
let configPath = opt("--config") ?? home + "/.config/switcher/config.json"

if args.first == "ctl" {
    let line = args.dropFirst().joined(separator: " ")
    guard let out = ctlSend(socketPath, line) else {
        FileHandle.standardError.write("switcher: not running (\(socketPath))\n".data(using: .utf8)!)
        exit(2)
    }
    print(out, terminator: "")
    exit(out.hasPrefix("error") ? 1 : 0)
}

let pilot = flag("--pilot")
let dry = flag("--dry")
let noTap = flag("--no-tap") || pilot

if ctlSend(socketPath, "ping") != nil {
    FileHandle.standardError.write("switcher: already running (\(socketPath))\n".data(using: .utf8)!)
    exit(0)
}

if let fonts = Bundle.main.resourceURL?.appendingPathComponent("fonts"),
   let files = try? FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil) {
    for f in files where f.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let store = ConfigStore(path: configPath)
let clock: Clock = pilot ? ManualClock() : RealClock()
let fake = FakeWorld()
let real: RealWorld? = pilot ? nil : RealWorld()
real?.dry = dry
let world: World = real ?? fake
let controller = Controller(world: world, store: store, clock: clock)
if !pilot {
    controller.screen = {
        let m = NSEvent.mouseLocation
        return (NSScreen.screens.first { $0.frame.contains(m) } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
    }
}
let panelHost = PanelHost(c: controller)
var sysOverride: Bool?
if pilot { controller.systemDark = { sysOverride ?? false } }
let appearanceKVO = pilot ? nil : app.observe(\.effectiveAppearance) { _, _ in DispatchQueue.main.async { controller.applyAppearance() } }
if !pilot {
    DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
        controller.applyAppearance()
    }
}
let keyTap = KeyTap(c: controller)
var trustTimer: Timer?

func startTap() {
    if noTap { return }
    if AXIsProcessTrusted() && keyTap.start() {
        real?.refresh()
        return
    }
    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
        if AXIsProcessTrusted() && keyTap.start() {
            t.invalidate()
            real?.refresh()
        }
    }
}

func handle(_ line: String) -> String {
    let parts = line.split(separator: " ").map(String.init)
    guard let cmd = parts.first else { return "error: empty" }
    let rest = Array(parts.dropFirst())
    switch cmd {
    case "ping":
        return "ok"
    case "state":
        var extra: [String: Any] = ["trusted": AXIsProcessTrusted(), "tap": keyTap.active, "pilot": pilot, "dry": dry,
                                    "panelVisible": panelHost.panel.isVisible,
                                    "fxDark": panelHost.fx.appearance?.name == .darkAqua]
        if let m = clock as? ManualClock { extra["timers"] = m.pendingCount }
        if let real { extra["tabError"] = real.tabError; extra["tabs"] = real.tabs.count; extra["apps"] = real.apps.map { $0.name } }
        if let real { extra["slackError"] = real.slackError }
        extra["channels"] = world.channels.map { ["id": $0.id, "name": $0.name, "detail": $0.detail] }
        if let real { extra["windows"] = real.apps.reduce(0) { $0 + $1.windows.count } }
        extra["tabList"] = world.tabs.map { ["window": $0.window, "id": $0.id, "active": $0.active, "host": $0.host] }
        return controller.stateJSON(extra: extra)
    case "key":
        for k in rest {
            guard let key = Key(rawValue: k) else { return "error: unknown key \(k)" }
            controller.key(key)
        }
        return "ok"
    case "event":
        guard rest.count >= 2, let code = UInt16(rest[1]) else { return "error: event down|up|flags KEYCODE [MODS]" }
        let mods = rest.count > 2 ? rest[2].split(separator: ",").map(String.init) : []
        var f: CGEventFlags = []
        var again = false
        for m in mods {
            switch m {
            case "cmd": f.insert(.maskCommand)
            case "opt": f.insert(.maskAlternate)
            case "shift": f.insert(.maskShift)
            case "repeat": again = true
            case "ctrl": f.insert(.maskControl)
            default: return "error: unknown modifier \(m)"
            }
        }
        guard let ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: rest[0] == "down") else { return "error: event" }
        if rest[0] == "flags" { ev.type = .flagsChanged }
        ev.flags = f
        if again { ev.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        let t: CGEventType = rest[0] == "flags" ? .flagsChanged : (rest[0] == "down" ? .keyDown : .keyUp)
        return keyTap.handle(t, ev) == nil ? "swallowed" : "passed"
    case "hover":
        let id = rest.first ?? "none"
        controller.hoverIcon = rest.count > 1 ? id + " " + rest[1] : nil
        if id == "none" { controller.hover = nil } else { controller.setHover(id, true) }
        return "ok"
    case "scroll":
        guard rest.count == 2, let n = Int(rest[1]) else { return "error: scroll COLUMN|columns N" }
        if rest[0] == "columns" { controller.scrollColumns(n) } else { controller.scroll(rest[0], n) }
        return "ok"
    case "click":
        guard let id = rest.first else { return "error: click ID" }
        controller.click(id)
        return "ok"
    case "icon":
        guard rest.count == 2 else { return "error: icon ID ACTION" }
        controller.iconAction(rest[0], rest[1])
        return "ok"
    case "shot":
        guard let p = rest.first else { return "error: shot PATH" }
        return panelHost.snapshot(p, backdrop: rest.count < 2)
    case "clock":
        guard let m = clock as? ManualClock else { return "error: real clock" }
        guard let a = rest.first else { return "error: clock +MS|settle" }
        if a == "settle" { m.settle() } else if a.hasPrefix("+"), let ms = Int(a.dropFirst()) { m.advance(ms) } else { return "error: clock +MS|settle" }
        return "ok"
    case "reset":
        guard pilot, let p = rest.first, let data = FileManager.default.contents(atPath: p) else { return "error: reset FIXTURE (pilot only)" }
        do {
            let f = try JSONDecoder().decode(Fixture.self, from: data)
            if controller.open { controller.closePanel() }
            fake.load(f)
            store.config = f.config ?? Config()
            store.save()
            controller.undo = []
            controller.applyAppearance()
            controller.build()
            return "ok"
        } catch { return "error: \(error)" }
    case "refresh":
        world.refresh()
        return "ok"
    case "system":
        guard pilot, let a = rest.first, ["dark", "light"].contains(a) else { return "error: system dark|light (pilot only)" }
        sysOverride = a == "dark"
        controller.applyAppearance()
        return "ok"
    case "reload":
        store.load()
        controller.applyAppearance()
        controller.build()
        return "ok"
    case "ax":
        guard rest.count == 3, let d = Int(rest[1]) else { return "error: ax BUNDLE DEPTH PATH" }
        return axDump(bundle: rest[0], depth: d, path: rest[2])
    case "axpress":
        guard let real, let id = rest.first, let s = NSRunningApplication.runningApplications(withBundleIdentifier: slackBundle).first else { return "error: axpress DOMID (slack running)" }
        let ok = real.slack.pressAny(s.processIdentifier, id)
        return ok ? "ok" : "error: not found"
    case "quit":
        DispatchQueue.main.async { exit(0) }
        return "ok"
    default:
        return "error: unknown command \(cmd)"
    }
}

let server = CtlServer(path: socketPath, handler: handle)
if !server.start() { FileHandle.standardError.write("switcher: can't listen on \(socketPath)\n".data(using: .utf8)!) }
startTap()
real?.refresh()
var nativeTimer: Timer?
var signalSources: [DispatchSourceSignal] = []
if !noTap {
    func syncNative() { nativeCommandTab(!(store.config.usesCommand && keyTap.active)) }
    atexit { nativeCommandTab(true) }
    for s in [SIGTERM, SIGINT, SIGHUP] {
        signal(s, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
        src.setEventHandler { exit(0) }
        src.resume()
        signalSources.append(src)
    }
    syncNative()
    nativeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        store.reloadIfChanged()
        syncNative()
    }
}
print("switcher ready pid \(getpid()) socket \(socketPath)\(pilot ? " pilot" : "")")
app.run()
