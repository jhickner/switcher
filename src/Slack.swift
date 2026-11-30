import Cocoa

let slackBundle = "com.tinyspeck.slackmacgap"

struct Chan: Codable, Equatable {
    var id: String
    var name: String
    var detail = ""
    var dm = false
}

final class SlackReader {
    private var outline: AXUIElement?
    private var pid: pid_t = 0

    private func classes(_ e: AXUIElement) -> String { axStr(e, "AXDOMClassList") ?? "" }

    private func findOutline(_ app: AXUIElement) -> AXUIElement? {
        var budget = 4000
        func walk(_ e: AXUIElement, _ inSidebar: Bool, _ d: Int) -> AXUIElement? {
            budget -= 1
            if budget < 0 || d > 40 { return nil }
            let side = inSidebar || classes(e).contains("p-channel_sidebar")
            if side && axStr(e, kAXRoleAttribute) == "AXOutline" { return e }
            for c in axChildren(e) { if let f = walk(c, side, d + 1) { return f } }
            return nil
        }
        let wins = (axAttr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        for w in wins { if let f = walk(w, false, 0) { return f } }
        return nil
    }

    private func rows(_ o: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = []
        func walk(_ e: AXUIElement, _ d: Int) {
            for c in axChildren(e) {
                let role = axStr(c, kAXRoleAttribute)
                if role == "AXRow" {
                    if let id = axStr(c, "AXDOMIdentifier"), id.range(of: "^[CDG][A-Z0-9]{6,}$", options: .regularExpression) != nil { out.append(c) }
                    if d < 3 { walk(c, d + 1) }
                } else if role == "AXGroup" && d < 3 {
                    walk(c, d + 1)
                }
            }
        }
        walk(o, 0)
        return out
    }

    private func outlineFor(_ p: pid_t) -> AXUIElement? {
        if p == pid, let o = outline, axStr(o, kAXRoleAttribute) == "AXOutline" { return o }
        let app = axEnableWeb(p)
        AXUIElementSetMessagingTimeout(app, 0.5)
        pid = p
        outline = findOutline(app)
        return outline
    }

    private func firstText(_ e: AXUIElement, _ d: Int) -> String? {
        for c in axChildren(e) {
            if axStr(c, kAXRoleAttribute) == "AXStaticText", let v = axStr(c, kAXValueAttribute) { return v }
            if d < 3, let v = firstText(c, d + 1) { return v }
        }
        return nil
    }

    func read(_ p: pid_t) -> [Chan]? {
        guard let o = outlineFor(p) else { return nil }
        var out: [Chan] = []
        for r in rows(o) {
            guard let id = axStr(r, "AXDOMIdentifier") else { continue }
            let g = axChildren(r).first { classes($0).contains("p-channel_sidebar__channel") }
            let cls = g.map(classes) ?? ""
            guard cls.contains("--unread"), !cls.contains("--muted") else { continue }
            let desc = axStr(r, kAXDescriptionAttribute) ?? ""
            var name = g.flatMap { firstText($0, 0) } ?? desc
            if let i = name.range(of: " (") { name = String(name[..<i.lowerBound]) }
            var detail = "new messages"
            if let m = desc.range(of: "has [0-9]+ (notification|mention|new message)", options: .regularExpression) {
                let n = desc[m].split(separator: " ")[1]
                detail = "\(n) new"
            }
            let dm = id.hasPrefix("D") || cls.contains("--mpim")
            out.append(Chan(id: id, name: name, detail: dm ? "DM · " + detail : detail, dm: dm))
        }
        return out
    }

    func press(_ p: pid_t, _ id: String) -> Bool {
        guard let o = outlineFor(p) else { return false }
        guard let r = rows(o).first(where: { axStr($0, "AXDOMIdentifier") == id }) else { return false }
        let target = axChildren(r).first { classes($0).contains("p-channel_sidebar__channel") } ?? r
        return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
    }

    func pressAny(_ p: pid_t, _ domID: String) -> Bool {
        guard let o = outlineFor(p) else { return false }
        func walk(_ e: AXUIElement, _ d: Int) -> AXUIElement? {
            for c in axChildren(e) {
                if axStr(c, "AXDOMIdentifier") == domID { return c }
                if d < 4, let f = walk(c, d + 1) { return f }
            }
            return nil
        }
        guard var e = walk(o, 0) else { return false }
        if let c = axChildren(e).first, axStr(e, kAXRoleAttribute) == "AXRow" { e = c }
        return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success
    }
}
