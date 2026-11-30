import Cocoa

func axAttr(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}

func axStr(_ e: AXUIElement, _ a: String) -> String? {
    guard let v = axAttr(e, a) else { return nil }
    if let s = v as? String { return s.isEmpty ? nil : s }
    if let n = v as? NSNumber { return n.stringValue }
    if let arr = v as? [String] { return arr.isEmpty ? nil : arr.joined(separator: ",") }
    return nil
}

func axChildren(_ e: AXUIElement) -> [AXUIElement] {
    (axAttr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func axEnableWeb(_ pid: pid_t) -> AXUIElement {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    return app
}

func axDump(bundle: String, depth: Int, path: String) -> String {
    guard let ra = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return "error: \(bundle) not running" }
    let app = axEnableWeb(ra.processIdentifier)
    var out = ""
    var count = 0
    func walk(_ e: AXUIElement, _ d: Int) {
        count += 1
        if count > 20000 { return }
        var line = String(repeating: " ", count: d) + (axStr(e, kAXRoleAttribute) ?? "?")
        for a in ["AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXIdentifier", "AXDOMClassList", "AXDOMIdentifier", "AXSelected", "AXExpanded", "AXHelp", "AXRoleDescription"] {
            if let s = axStr(e, a) { line += " \(a.dropFirst(2))=\(s.prefix(160).replacingOccurrences(of: "\n", with: "⏎"))" }
        }
        var names: CFArray?
        if AXUIElementCopyActionNames(e, &names) == .success, let n = names as? [String], !n.isEmpty { line += " actions=" + n.joined(separator: ",") }
        out += line + "\n"
        if d < depth { for c in axChildren(e) { walk(c, d + 1) } }
    }
    let t0 = Date()
    walk(app, 0)
    out += "ms=\(Int(Date().timeIntervalSince(t0) * 1000))\n"
    do { try out.write(toFile: path, atomically: true, encoding: .utf8) } catch { return "error: \(error)" }
    return "ok \(count) nodes"
}
