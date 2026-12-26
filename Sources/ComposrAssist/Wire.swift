import ComposrCore
import Foundation

/// How the helper talks to the running app: a private socket file only this user can open. One line of JSON each way.
public enum Wire {
    /// `COMPOSR_SOCKET` points test copies elsewhere, so they never answer for the real app.
    public static var path: String {
        if let p = ProcessInfo.processInfo.environment["COMPOSR_SOCKET"], !p.isEmpty { return p }
        return Folders.support.appendingPathComponent("assistant.sock").path
    }
    static func address(_ path: String) -> (sockaddr_un, socklen_t)? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let b = Array(path.utf8)
        guard b.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { p in for (i, x) in b.enumerated() { p[i] = x } }
        return (a, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
    static func connect(_ path: String) -> Int32? {
        guard let (addr, len) = address(path) else { return nil }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var a = addr
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, len) } }
        if r != 0 {
            close(s)
            return nil
        }
        return s
    }
    static func send(_ s: Int32, _ d: Data) -> Bool {
        d.withUnsafeBytes { b in
            var at = 0
            while at < b.count {
                let n = write(s, b.baseAddress! + at, b.count - at)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                at += n
            }
            return true
        }
    }
    /// Reads up to the next line break. Nil when the other side is gone.
    static func line(_ s: Int32, _ rest: inout Data, limit: Int = 8_000_000) -> Data? {
        while true {
            if let i = rest.firstIndex(of: 10) {
                let l = Data(rest[rest.startIndex..<i])
                rest = Data(rest[rest.index(after: i)...])
                return l
            }
            guard rest.count < limit else { return nil }
            var b = [UInt8](repeating: 0, count: 65536)
            let n = read(s, &b, b.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { return nil }
            rest.append(contentsOf: b[0..<n])
        }
    }

    /// Asks the app to do something. Nil when it isn't running.
    public static func ask(_ tool: String, _ args: JSON, client: String, path: String = Wire.path) -> Reply? {
        guard let s = connect(path) else { return nil }
        defer { close(s) }
        guard send(s, JSON.object(["tool": .string(tool), "args": args, "client": .string(client)]).data + [10]) else { return nil }
        var rest = Data()
        guard let l = line(s, &rest), let j = JSON.parse(l), let t = j["text"].text else {
            return Reply("Composr closed before it could answer. Look at the song to see where things stand.", failed: true)
        }
        return Reply(t, failed: j["failed"].bool == true)
    }

    /// The app's end.
    public final class Server: @unchecked Sendable {
        private var sock: Int32 = -1
        private let path: String, answer: @Sendable (String, JSON, String) async -> Reply
        public init(path: String = Wire.path, _ f: @escaping @Sendable (String, JSON, String) async -> Reply) {
            self.path = path
            answer = f
        }
        /// False when another copy of Composr already answers here, or the socket can't be made.
        @discardableResult public func start() -> Bool {
            guard sock < 0 else { return true }
            let dir = (path as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let c = Wire.connect(path) {
                close(c)
                return false
            }
            // Only a leftover socket is ever removed, never some other file.
            var st = stat()
            if lstat(path, &st) == 0 {
                guard st.st_mode & S_IFMT == S_IFSOCK else { return false }
                unlink(path)
            }
            guard let (addr, len) = Wire.address(path) else { return false }
            let s = socket(AF_UNIX, SOCK_STREAM, 0)
            guard s >= 0 else { return false }
            var a = addr
            let old = umask(0o177)
            let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) } }
            umask(old)
            guard r == 0, listen(s, 8) == 0 else {
                close(s)
                return false
            }
            sock = s
            let t = Thread { [weak self] in
                while true {
                    let c = accept(s, nil, nil)
                    if c < 0 {
                        if errno == EINTR || errno == ECONNABORTED { continue }
                        return
                    }
                    self?.serve(c)
                }
            }
            t.name = "composr.assistant"
            t.start()
            return true
        }
        public func stop() {
            guard sock >= 0 else { return }
            let s = sock
            sock = -1
            shutdown(s, SHUT_RDWR)
            close(s)
            unlink(path)
        }
        private func serve(_ c: Int32) {
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else {
                close(c)
                return
            }
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let f = answer
            Thread.detachNewThread {
                var rest = Data()
                while let l = Wire.line(c, &rest) {
                    let done = DispatchSemaphore(value: 0)
                    nonisolated(unsafe) var r = Reply("That isn't a request Composr understands.", failed: true)
                    if let j = JSON.parse(l), let t = j["tool"].text {
                        Task.detached {
                            r = await f(t, j["args"], j["client"].text ?? "An assistant")
                            done.signal()
                        }
                        done.wait()
                    }
                    if !Wire.send(c, JSON.object(["text": .string(r.text), "failed": .bool(r.failed)]).data + [10]) { break }
                }
                close(c)
            }
        }
    }
}
