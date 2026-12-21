import Foundation
import Network
import Combine
import Darwin

/// A temporary, Wi-Fi-only receiver. Never sends a reply and cannot access any recording.
final class Remote: ObservableObject {
    @Published private(set) var deadline: Date?
    @Published private(set) var message = ""
    @Published private(set) var address = ""
    @Published private(set) var key = ""
    @Published var prompt = false
    private var gate = RequestGate()
    private var listener: NWListener?
    private var inbound = [UUID: NWConnection]()
    private var expiry: DispatchWorkItem?
    private let preference = "localControl.key.v1"

    init() {
        key = UserDefaults.standard.string(forKey: preference) ?? ""
        if key.isEmpty { rotate() }
    }

    func rotate() {
        close()
        key = RequestGate.freshKey()
        UserDefaults.standard.set(key, forKey: preference)
    }

    func refreshAddress() {
        address = Self.ip() ?? ""
    }

    static func ip() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let addr = item.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name) == "en0" else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(buf.count)
            let status = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buf, size, nil, 0, NI_NUMERICHOST)
            if status == 0 { return String(cString: buf) }
        }
        return nil
    }

    func arm() {
        close()
        deadline = Date().addingTimeInterval(CaptureRules.waitSeconds)
        let item = DispatchWorkItem { [weak self] in self?.close() }
        expiry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + CaptureRules.waitSeconds, execute: item)
        resume()
    }
    func resume() {
        refreshAddress()
        guard let deadline else { return }
        guard deadline > Date() else { close(); return }
        guard listener == nil else { return }
        guard !address.isEmpty else { close(); message = "Connecte l’iPhone au Wi-Fi de ton PC."; return }
        do {
            let parameters = NWParameters.udp
            parameters.requiredInterfaceType = .wifi
            let server = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: CaptureRules.port)!)
            listener = server
            message = "Ouverture de l’écoute locale…"
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server, self.listener === server else { return }
                switch state {
                case .ready: self.message = "En attente d’une demande du PC."
                case .failed(let error):
                    self.close()
                    self.message = "Réseau local indisponible. \(error.localizedDescription)"
                default: break
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                guard let self, let server, self.listener === server, self.inbound.count < 8 else {
                    connection.cancel()
                    return
                }
                self.accept(connection)
            }
            server.start(queue: .main)
        } catch {
            close()
            message = error.localizedDescription
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        inbound[id] = connection
        connection.start(queue: .main)
        connection.receiveMessage { [weak self] data, _, _, _ in
            guard let self, let current = self.inbound.removeValue(forKey: id) else { return }
            current.cancel()
            guard let data, let deadline = self.deadline, deadline > Date() else { return }
            let secret = self.key
            guard self.gate.accept(data, key: secret, now: Int64(Date().timeIntervalSince1970)) else { return }
            self.close()
            self.prompt = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.inbound.removeValue(forKey: id)?.cancel()
        }
    }

    func suspend() {
        listener?.cancel()
        listener = nil
        inbound.values.forEach { $0.cancel() }
        inbound.removeAll()
    }
    func close() {
        suspend()
        expiry?.cancel()
        expiry = nil
        deadline = nil
        message = ""
        prompt = false
    }
}
