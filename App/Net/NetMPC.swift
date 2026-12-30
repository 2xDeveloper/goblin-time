import Foundation
import MultipeerConnectivity

// MultipeerConnectivity transport. Delegate callbacks arrive on MPC's queues: everything is pushed into a locked
// inbox that GameSession drains on the game loop / main timer. Peer keys are MCPeerID display names.

enum NetMPCEvent {
    case data(peer: String, data: Data)
    case connected(peer: String)
    case disconnected(peer: String)
    case hostFound(id: String, name: String, players: Int, version: Int)
    case hostLost(id: String)
}

final class NetMPC: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    static let serviceType = "goblintime"

    private let lock = NSLock()
    private var inbox: [NetMPCEvent] = []
    private var connected: [String: MCPeerID] = [:]
    private var found: [String: MCPeerID] = [:]
    private let me: MCPeerID
    private let session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var stopped = false
    let maxHumans = Tune.maxPlayers

    /// Display name = profile name + short random suffix (names must be unique and <= 63 bytes).
    static func peerName(_ profileName: String) -> String {
        var base = ""
        for ch in profileName.trimmingCharacters(in: .whitespacesAndNewlines) {
            if (base + String(ch)).utf8.count > 36 { break }
            base.append(ch)
        }
        if base.isEmpty { base = "Player" }
        let suffix = String(format: "%03X", Int.random(in: 0..<0x1000))
        return base + " #" + suffix
    }

    init(profileName: String) {
        me = MCPeerID(displayName: NetMPC.peerName(profileName))
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    // MARK: Inbox

    func drain() -> [NetMPCEvent] {
        lock.lock(); defer { lock.unlock() }
        if inbox.isEmpty { return [] }
        let e = inbox
        inbox.removeAll(keepingCapacity: true)
        return e
    }

    private func push(_ e: NetMPCEvent) {
        lock.lock()
        if inbox.count < 20000 { inbox.append(e) }
        lock.unlock()
    }

    // MARK: Host

    func startAdvertising(info: [String: String]) {
        stopAdvertising()
        let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: info, serviceType: Self.serviceType)
        a.delegate = self
        advertiser = a
        a.startAdvertisingPeer()
    }

    func stopAdvertising() {
        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        lock.lock()
        let accept = !stopped && connected.count + 1 < maxHumans
        lock.unlock()
        invitationHandler(accept, accept ? session : nil)
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {}

    // MARK: Client

    func startBrowsing() {
        stopBrowsing()
        let b = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
        b.delegate = self
        browser = b
        b.startBrowsingForPeers()
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil
    }

    func invite(hostID: String) -> Bool {
        lock.lock(); let p = found[hostID]; lock.unlock()
        guard let peer = p, let b = browser else { return false }
        b.invitePeer(peer, to: session, withContext: nil, timeout: 15)
        return true
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let id = peerID.displayName
        lock.lock(); found[id] = peerID; lock.unlock()
        let name = info?["n"] ?? (id + "'s shop")
        let players = Int(info?["p"] ?? "") ?? 1
        let version = Int(info?["v"] ?? "") ?? 0
        push(.hostFound(id: id, name: name, players: players, version: version))
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let id = peerID.displayName
        lock.lock(); found[id] = nil; lock.unlock()
        push(.hostLost(id: id))
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {}

    // MARK: Sending

    func send(_ data: Data, to peer: String, reliable: Bool) {
        lock.lock(); let p = connected[peer]; lock.unlock()
        guard let target = p else { return }
        do { try session.send(data, toPeers: [target], with: reliable ? .reliable : .unreliable) } catch {}
    }

    func stop(after delay: TimeInterval = 0) {
        lock.lock(); stopped = true; lock.unlock()
        stopAdvertising()
        stopBrowsing()
        let s = session
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { s.disconnect() }
        } else {
            s.disconnect()
        }
    }

    // MARK: MCSessionDelegate

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let name = peerID.displayName
        switch state {
        case .connected:
            lock.lock(); connected[name] = peerID; lock.unlock()
            push(.connected(peer: name))
        case .notConnected:
            lock.lock(); connected[name] = nil; lock.unlock()
            push(.disconnected(peer: name))
        default:
            break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        push(.data(peer: peerID.displayName, data: data))
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        certificateHandler(true)
    }
}
