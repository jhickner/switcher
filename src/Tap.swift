import Cocoa
import Carbon

final class KeyTap {
    let c: Controller
    var tap: CFMachPort?
    var held: Set<Int> = []

    init(c: Controller) { self.c = c }

    var active: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: { _, type, ev, ctx in
            let me = Unmanaged<KeyTap>.fromOpaque(ctx!).takeUnretainedValue()
            return me.handle(type, ev)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    static func map(_ code: Int, shift: Bool) -> Key? {
        switch code {
        case kVK_Tab: return shift ? .shiftTab : .tab
        case kVK_ANSI_Grave: return .grave
        case kVK_UpArrow: return .up
        case kVK_DownArrow: return .down
        case kVK_LeftArrow: return .left
        case kVK_RightArrow: return .right
        case kVK_ANSI_W: return .w
        case kVK_ANSI_X: return .x
        case kVK_ANSI_Q: return .q
        case kVK_ANSI_M: return .m
        case kVK_ANSI_N: return .n
        case kVK_ANSI_P: return .p
        case kVK_ANSI_Z: return .z
        case kVK_Escape: return .esc
        case kVK_Return, kVK_ANSI_KeypadEnter: return .ret
        default: return nil
        }
    }

    func handle(_ type: CGEventType, _ ev: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(ev)
        }
        let f = ev.flags
        let code = Int(ev.getIntegerValueField(.keyboardEventKeycode))
        if code == kVK_Tab && type == .keyDown && !c.open { c.store.reloadIfChanged() }
        let cmd = c.config.usesCommand
        let mod: CGEventFlags = cmd ? .maskCommand : .maskAlternate
        let other: CGEventFlags = cmd ? .maskAlternate : .maskCommand
        if type == .flagsChanged {
            if c.open && !f.contains(mod) { c.key(.release) }
            return Unmanaged.passUnretained(ev)
        }
        if code == kVK_Tab && f.contains(mod) && !f.contains(other) && !f.contains(.maskControl) {
            if type == .keyDown { c.key(f.contains(.maskShift) ? .optShiftTab : .optTab) }
            return nil
        }
        let again = ev.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if c.open {
            if type == .keyDown {
                held.insert(code)
                if let k = KeyTap.map(code, shift: f.contains(.maskShift)), !again || (k != .w && k != .x) { c.key(k) }
            } else {
                held.remove(code)
            }
            return nil
        }
        if type == .keyDown && again && held.contains(code) { return nil }
        if held.remove(code) != nil && type == .keyUp { return nil }
        return Unmanaged.passUnretained(ev)
    }
}
