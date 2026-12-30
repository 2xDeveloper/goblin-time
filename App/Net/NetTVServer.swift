import Foundation
import Network
import Darwin

// TV dashboard: a tiny HTTP/1.1 server (Network.framework) that the HOST phone (or a solo game) runs on the local Wi-Fi.
// A laptop on the same Wi-Fi opens http://<phone ip>:8080 and shows join info + live stats. Nothing is installed.
// The game loop only ever calls `setState` / `setLevel` (store a string under a lock); all socket work is on `queue`.

final class NetTV: ObservableObject {
    static let shared = NetTV()

    /// "http://<phone ip>:8080" when serving and on Wi-Fi, else nil. Published on the main thread.
    @Published private(set) var address: String?
    /// True while the server is listening (even without a Wi-Fi address).
    @Published private(set) var running = false

    private let queue = DispatchQueue(label: "goblintime.tv", qos: .utility)
    private let lock = NSLock()
    private var listener: NWListener?
    private var wanted = false
    private var portIndex = 0
    private var port: UInt16 = 0
    private var ip: String?
    private var stateJSON = "{\"phase\":\"none\"}"
    private var levelJSON = "{}"
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private static let ports: [UInt16] = [8080, 8081, 8082, 8083, 8084, 8085, 8086, 8087, 8088, 8089]
    private static let maxConnections = 24

    // MARK: Control

    func start() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            if self.wanted && self.listener != nil { self.lock.unlock(); return }
            self.wanted = true
            self.portIndex = 0
            self.lock.unlock()
            self.listen()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            self.wanted = false
            let l = self.listener
            self.listener = nil
            let conns = Array(self.connections.values)
            self.connections.removeAll()
            self.port = 0
            self.lock.unlock()
            l?.cancel()
            for c in conns { c.cancel() }
            DispatchQueue.main.async { self.running = false; self.address = nil }
        }
    }

    /// Called by the game loop (any thread). Cheap: just stores the string.
    func setState(_ json: String) {
        lock.lock(); stateJSON = json; lock.unlock()
    }

    func setLevel(_ json: String) {
        lock.lock(); levelJSON = json; lock.unlock()
    }

    var currentPort: Int { lock.lock(); defer { lock.unlock() }; return Int(port) }
    var currentIP: String? { lock.lock(); defer { lock.unlock() }; return ip }

    /// Re-read the Wi-Fi address (it can change when the phone joins a network) and publish it for the UI.
    func refreshAddress() {
        queue.async { [weak self] in self?.updateAddress() }
    }

    private func updateAddress() {
        let found = NetTV.wifiIPv4()
        lock.lock()
        ip = found
        let p = port
        let live = listener != nil && p != 0
        lock.unlock()
        let addr: String? = (live && found != nil) ? "http://\(found ?? ""):\(p)" : nil
        DispatchQueue.main.async {
            if self.address != addr { self.address = addr }
        }
    }

    // MARK: Listener

    private func listen() {
        lock.lock()
        let wantedNow = wanted
        let idx = portIndex
        lock.unlock()
        guard wantedNow else { return }
        guard idx < NetTV.ports.count else {
            DispatchQueue.main.async { self.running = false; self.address = nil }
            return
        }
        let p = NetTV.ports[idx]
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: p) else { return }
            let l = try NWListener(using: params, on: nwPort)
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self = self, let l = l else { return }
                switch state {
                case .ready:
                    self.lock.lock(); self.port = p; self.lock.unlock()
                    DispatchQueue.main.async { self.running = true }
                    self.updateAddress()
                case .failed:
                    self.portBusy(l)
                case .waiting(let err):
                    if case .posix(let code) = err, code == .EADDRINUSE { self.portBusy(l) }
                    else { self.updateAddress() }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            lock.lock(); listener = l; lock.unlock()
            l.start(queue: queue)
        } catch {
            lock.lock(); portIndex += 1; lock.unlock()
            queue.async { [weak self] in self?.listen() }
        }
    }

    private func portBusy(_ l: NWListener) {
        l.cancel()
        lock.lock()
        if listener === l { listener = nil }
        portIndex += 1
        lock.unlock()
        queue.async { [weak self] in self?.listen() }
    }

    // MARK: Connections (all on `queue`)

    private func accept(_ c: NWConnection) {
        lock.lock()
        let tooMany = connections.count >= NetTV.maxConnections
        if !tooMany { connections[ObjectIdentifier(c)] = c }
        lock.unlock()
        if tooMany { c.cancel(); return }
        let key = ObjectIdentifier(c)
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled:
                self?.lock.lock(); self?.connections[key] = nil; self?.lock.unlock()
            default: break
            }
        }
        c.start(queue: queue)
        // A client that never sends a full request gets dropped.
        queue.asyncAfter(deadline: .now() + 5) { [weak c] in c?.cancel() }
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self = self else { c.cancel(); return }
            if error != nil { c.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            let end = Data([13, 10, 13, 10])
            if buf.range(of: end) != nil || buf.count >= 8192 || (isComplete && !buf.isEmpty) {
                self.respond(c, request: buf)
            } else if isComplete {
                c.cancel()
            } else {
                self.receive(c, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, request: Data) {
        let text = String(decoding: request.prefix(2048), as: UTF8.self)
        let line = text.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let parts = line.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { return send(c, status: "400 Bad Request", type: "text/plain", body: "bad request") }
        let method = parts[0]
        guard method == "GET" || method == "HEAD" else { return send(c, status: "405 Method Not Allowed", type: "text/plain", body: "GET only") }
        var path = parts[1]
        if let q = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<q]) }
        let head = method == "HEAD"
        switch path {
        case "/", "/index.html":
            send(c, status: "200 OK", type: "text/html; charset=utf-8", body: NetTVPage.html, headOnly: head)
        case "/state.json":
            lock.lock(); let s = stateJSON; lock.unlock()
            send(c, status: "200 OK", type: "application/json; charset=utf-8", body: s, headOnly: head)
        case "/level.json":
            lock.lock(); let s = levelJSON; lock.unlock()
            send(c, status: "200 OK", type: "application/json; charset=utf-8", body: s, headOnly: head)
        case "/favicon.ico":
            send(c, status: "204 No Content", type: "image/x-icon", body: "", headOnly: true)
        default:
            send(c, status: "404 Not Found", type: "text/plain", body: "not found", headOnly: head)
        }
    }

    private func send(_ c: NWConnection, status: String, type: String, body: String, headOnly: Bool = false) {
        let bytes = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\nCache-Control: no-store\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        var out = Data(header.utf8)
        if !headOnly { out.append(bytes) }
        c.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: Wi-Fi address

    /// IPv4 of the Wi-Fi interface (en0). nil when not on Wi-Fi.
    static func wifiIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        var fallback: String?
        while let p = cur {
            let ifa = p.pointee
            cur = ifa.ifa_next
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(ifa.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let r = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard r == 0 else { continue }
            let addr = String(cString: host)
            if addr.hasPrefix("169.254.") { continue }
            if name == "en0" { return addr }
            if fallback == nil && name.hasPrefix("en") { fallback = addr }
        }
        return fallback
    }
}
