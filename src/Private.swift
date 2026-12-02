import Cocoa

@_silgen_name("_AXUIElementGetWindow") func _AXUIElementGetWindow(_ e: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
@_silgen_name("_SLPSSetFrontProcessWithOptions") func _SLPSSetFrontProcessWithOptions(_ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ wid: CGWindowID, _ mode: UInt32) -> CGError
@_silgen_name("SLPSPostEventRecordTo") func SLPSPostEventRecordTo(_ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ bytes: UnsafeMutablePointer<UInt8>) -> CGError
@_silgen_name("GetProcessForPID") func GetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

func makeKey(_ psn: inout ProcessSerialNumber, _ wid: CGWindowID) {
    var wid = wid
    var pt = CGPoint(x: 300_000, y: 300_000)
    var b = [UInt8](repeating: 0, count: 0x100)
    b[0x04] = 0xF8
    b[0x3A] = 0x10
    memcpy(&b[0x10], &pt, 16)
    memcpy(&b[0x20], &pt, 16)
    memcpy(&b[0x3C], &wid, 4)
    b.withUnsafeMutableBufferPointer { p in
        p[0x08] = 1
        _ = SLPSPostEventRecordTo(&psn, p.baseAddress!)
        p[0x08] = 2
        _ = SLPSPostEventRecordTo(&psn, p.baseAddress!)
    }
}

@_silgen_name("CGSSetSymbolicHotKeyEnabled") func CGSSetSymbolicHotKeyEnabled(_ hotKey: Int, _ enabled: Bool) -> CGError

func nativeCommandTab(_ on: Bool) {
    for k in [1, 2] { _ = CGSSetSymbolicHotKeyEnabled(k, on) }
}
