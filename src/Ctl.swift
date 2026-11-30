import Foundation

private func sockAddr(_ path: String) -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8.prefix(103))
    withUnsafeMutableBytes(of: &a.sun_path) { raw in
        for (i, b) in bytes.enumerated() { raw[i] = b }
        raw[bytes.count] = 0
    }
    return a
}

final class CtlServer {
    let path: String
    let handler: (String) -> String
    private var fd: Int32 = -1

    init(path: String, handler: @escaping (String) -> String) {
        self.path = path
        self.handler = handler
    }

    func start() -> Bool {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var a = sockAddr(path)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0, listen(fd, 8) == 0 else { return false }
        chmod(path, 0o600)
        let t = Thread { [self] in
            while true {
                let cfd = accept(fd, nil, nil)
                if cfd < 0 { continue }
                var buf = [UInt8](repeating: 0, count: 65536)
                var data = Data()
                while !data.contains(10) {
                    let n = read(cfd, &buf, buf.count)
                    if n <= 0 { break }
                    data.append(contentsOf: buf[0..<n])
                }
                let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let out = DispatchQueue.main.sync { self.handler(line) } + "\n"
                _ = out.utf8CString.withUnsafeBufferPointer { write(cfd, $0.baseAddress, $0.count - 1) }
                close(cfd)
            }
        }
        t.start()
        return true
    }
}

func ctlSend(_ path: String, _ line: String) -> String? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var a = sockAddr(path)
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard ok == 0 else { return nil }
    let msg = line + "\n"
    _ = msg.utf8CString.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count - 1) }
    var out = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        out.append(contentsOf: buf[0..<n])
    }
    return String(decoding: out, as: UTF8.self)
}
