import Cocoa

let chromeBundle = "com.google.Chrome"

struct Win: Codable, Equatable {
    var id: UInt32
    var title: String
    var minimized: Bool = false
}

struct AppEntry: Codable, Equatable {
    var pid: Int32
    var bundle: String
    var name: String
    var windows: [Win] = []
    var hidden: Bool = false

    var title: String { (windows.first { !$0.minimized } ?? windows.first)?.title ?? "" }
}

struct Tab: Codable, Equatable {
    var window: Int
    var id: Int
    var title: String
    var url: String
    var active: Bool = false
    var minimized: Bool?

    var host: String { Config.host(url) }
}

enum Act {
    case activateApp(Int32)
    case activateWindow(Int32, UInt32)
    case activateTab(Tab)
    case activateChannel(Int32, Chan)
    case closeWindow(Int32, UInt32)
    case closeTab(Tab)
    case closeTabWindow(Int)
    case quit(Int32)

    var text: String {
        switch self {
        case .activateApp(let p): return "activate app \(p)"
        case .activateWindow(let p, let w): return "activate window \(p) \(w)"
        case .activateTab(let t): return "activate tab \(t.window) \(t.id)"
        case .activateChannel(_, let c): return "activate channel \(c.id)"
        case .closeWindow(let p, let w): return "close window \(p) \(w)"
        case .closeTab(let t): return "close tab \(t.window) \(t.id)"
        case .closeTabWindow(let w): return "close tab window \(w)"
        case .quit(let p): return "quit \(p)"
        }
    }
}

protocol World: AnyObject {
    var apps: [AppEntry] { get }
    var tabs: [Tab] { get }
    var channels: [Chan] { get }
    var frontPID: Int32 { get }
    var onChange: (() -> Void)? { get set }
    var log: [String] { get }
    func refresh()
    func perform(_ a: Act)
    func icon(_ bundle: String) -> NSImage?
    func favicon(_ host: String) -> NSImage?
}

final class IconCache {
    private var apps: [String: NSImage] = [:]

    func app(_ bundle: String) -> NSImage? {
        if let i = apps[bundle] { return i }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        i.size = NSSize(width: 36, height: 36)
        apps[bundle] = i
        return i
    }
}

struct Fixture: Codable {
    var front: Int32
    var apps: [AppEntry]
    var tabs: [Tab]
    var channels: [Chan]?
    var config: Config?
}

final class FakeWorld: World {
    var apps: [AppEntry] = []
    var tabs: [Tab] = []
    var channels: [Chan] = []
    var frontPID: Int32 = 0
    var onChange: (() -> Void)?
    var log: [String] = []
    var refreshes = 0
    let icons = IconCache()

    func load(_ f: Fixture) {
        apps = f.apps
        tabs = f.tabs
        channels = f.channels ?? []
        frontPID = f.front
        log = []
        refreshes = 0
    }

    func refresh() { refreshes += 1 }

    func perform(_ a: Act) {
        log.append(a.text)
        switch a {
        case .activateApp(let p), .activateWindow(let p, _):
            if let i = apps.firstIndex(where: { $0.pid == p }) { apps.insert(apps.remove(at: i), at: 0) }
            frontPID = p
        case .activateTab(let t):
            for i in tabs.indices where tabs[i].window == t.window { tabs[i].active = tabs[i].id == t.id }
            if let c = apps.firstIndex(where: { $0.bundle == chromeBundle }) {
                frontPID = apps[c].pid
                apps.insert(apps.remove(at: c), at: 0)
            }
        case .activateChannel(let p, let c):
            channels.removeAll { $0.id == c.id }
            if let i = apps.firstIndex(where: { $0.pid == p }) { apps.insert(apps.remove(at: i), at: 0) }
            frontPID = p
        case .closeWindow(let p, let w):
            if let i = apps.firstIndex(where: { $0.pid == p }) { apps[i].windows.removeAll { $0.id == w } }
        case .closeTab(let t):
            tabs.removeAll { $0.window == t.window && $0.id == t.id }
        case .closeTabWindow(let w):
            tabs.removeAll { $0.window == w }
        case .quit(let p):
            apps.removeAll { $0.pid == p }
        }
        onChange?()
    }

    func icon(_ bundle: String) -> NSImage? { icons.app(bundle) }
    func favicon(_ host: String) -> NSImage? { nil }
}
