import Foundation

enum Group: String { case desk, drawer }

struct Config: Codable, Equatable {
    var desk: [String] = []
    var drawer: [String] = []
    var never: [String] = []
    var popOut: [String] = []
    var hintDelay: Double = 0.7
    var showDelay: Double = 0.06
    var appearance: String = "system"
    var activation: String = "option"

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        desk = try c.decodeIfPresent([String].self, forKey: .desk) ?? []
        drawer = try c.decodeIfPresent([String].self, forKey: .drawer) ?? []
        never = try c.decodeIfPresent([String].self, forKey: .never) ?? []
        popOut = try c.decodeIfPresent([String].self, forKey: .popOut) ?? []
        hintDelay = try c.decodeIfPresent(Double.self, forKey: .hintDelay) ?? 0.7
        showDelay = try c.decodeIfPresent(Double.self, forKey: .showDelay) ?? 0.06
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "system"
        activation = try c.decodeIfPresent(String.self, forKey: .activation) ?? "option"
    }

    var usesCommand: Bool { ["command", "cmd", "⌘"].contains(activation.lowercased()) }

    func group(_ bundle: String, hasWindows: Bool) -> Group {
        if drawer.contains(bundle) { return .drawer }
        if desk.contains(bundle) { return .desk }
        return hasWindows ? .desk : .drawer
    }

    mutating func setGroup(_ bundle: String, _ g: Group) {
        desk.removeAll { $0 == bundle }
        drawer.removeAll { $0 == bundle }
        if g == .desk { desk.append(bundle) } else { drawer.append(bundle) }
    }

    func rules(matching url: String) -> [String] {
        let bare = Config.bare(url)
        return popOut.filter { fnmatch($0, bare, 0) == 0 || fnmatch($0, bare + "/", 0) == 0 }
    }

    static func bare(_ url: String) -> String {
        var s = url
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        return s
    }

    static func host(_ url: String) -> String {
        let b = bare(url)
        return String(b.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? Substring(b))
    }
}

final class ConfigStore {
    let path: String
    var config = Config()
    private var mtime: Date?

    init(path: String) {
        self.path = path
        if !FileManager.default.fileExists(atPath: path) { save() }
        load()
    }

    func load() {
        guard let data = FileManager.default.contents(atPath: path) else { return }
        do {
            config = try JSONDecoder().decode(Config.self, from: data)
        } catch {
            FileHandle.standardError.write("switcher: config \(path): \(error)\n".data(using: .utf8)!)
        }
        mtime = modified()
    }

    func reloadIfChanged() {
        if modified() != mtime { load() }
    }

    func save() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let data = try? e.encode(config) {
            FileManager.default.createFile(atPath: path, contents: data + Data("\n".utf8))
        }
        mtime = modified()
    }

    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}
