import Foundation
import Combine
import Network
import Security
import CryptoKit

final class AndroidTVRemote: ObservableObject {
    private static let identityQueue = DispatchQueue(label: "local.tclmirror.remote.identity", qos: .userInitiated)
    @Published private(set) var status = "Associe la télécommande avec le code affiché par Android TV."
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published private(set) var needsCode = false
    @Published private(set) var selectedHost = ""
    @Published private(set) var televisionIsOn: Bool?
    @Published private(set) var televisionModel = ""
    private var connection: NWConnection?
    private var identity: TVIdentity?
    private var peerCertificate: SecCertificate?
    private var framer = TVWire.Framer()
    private var timeout: DispatchWorkItem?
    private var attempt = UUID()
    private var pairing = false
    private var phase = 0
    private var features: UInt64 = 0
    private var pendingWrites = 0
    private var heldKeys = Set<UInt64>()

    func connect(host: String, pair: Bool) {
        disconnect()
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty, host.count <= 253,
              !host.contains(where: { $0.isWhitespace }), !host.contains("/"), !host.contains("://") else {
            status = "Saisis une adresse IP ou le nom réseau de ta TV, sans port ni http://."; return
        }
        selectedHost = host; pairing = pair; busy = true
        status = "Préparation de la connexion sécurisée…"
        let token = attempt
        // RSA generation may be slow. Never block the interface or screen capture queue.
        Self.identityQueue.async { [weak self] in
            let result = Result { try TVIdentity.loadOrCreate() }
            DispatchQueue.main.async {
                guard let self = self, self.attempt == token else { return }
                do { self.identity = try result.get(); try self.open(host: host, pair: pair, token: token) }
                catch { self.fail(error.localizedDescription) }
            }
        }
    }

    private func open(host: String, pair: Bool, token: UUID) throws {
        guard let identity = identity, let localIdentity = sec_identity_create(identity.identity) else {
            throw TVRemoteError.message("Identité TLS indisponible.")
        }
        let pin = try TVPeerStore.read(host)
        guard pair || pin != nil else {
            throw TVRemoteError.message("Première connexion : appuie sur Associer avec un code TV.")
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, localIdentity)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [weak self] _, trust, complete in
            guard let self = self, self.attempt == token else { complete(false); return }
            let trustRef = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(trustRef) as? [SecCertificate],
                  let certificate = chain.first else { complete(false); return }
            let fingerprint = Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data))
            // Self-signed TV certificates: accept provisionally only while explicitly pairing.
            // The six-character code authenticates both RSA keys before we persist the pin.
            guard pair || fingerprint == pin else {
                self.status = "Le certificat de la TV a changé. Vérifie la TV puis refais l’association."
                complete(false); return
            }
            self.peerCertificate = certificate
            complete(true)
        }, .main)
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true; tcp.connectionTimeout = 12
        let connection = NWConnection(host: NWEndpoint.Host(host), port: pair ? 6467 : 6466,
                                      using: NWParameters(tls: tls, tcp: tcp))
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self, self.attempt == token else { return }
            switch state {
            case .ready:
                self.status = pair ? "Demande d’association à la TV…" : "Initialisation de la télécommande…"
                self.receive(connection, token: token)
                if pair {
                    self.phase = 1
                    self.send(TVWire.pairing(10, TVWire.string(1, "atvremote") + TVWire.string(2, "TCL Mirror iPhone")))
                }
                self.armTimeout(12, "La TV ne répond pas. Vérifie Android TV Remote Service et le réseau Wi-Fi.")
            case .waiting:
                self.status = "Connexion en attente : vérifie que la TV est allumée et sur le même réseau."
            case .failed(let error): self.fail("Connexion impossible : \(error.localizedDescription). Réessaie ou refais l’association.")
            case .cancelled: self.fail("Télécommande déconnectée.")
            default: break
            }
        }
        connection.start(queue: .main)
        armTimeout(15, "TV inaccessible. Allume-la et vérifie le réseau. Android TV Remote Service v2 est nécessaire.")
    }

    func submit(code: String) {
        guard needsCode, let identity = identity, let certificate = peerCertificate,
              let serverKey = SecCertificateCopyKey(certificate) else { return }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else {
            status = "Entre les 6 caractères du code TV (0–9 et A–F)."; return
        }
        do {
            let chars = Array(code)
            let bytes = stride(from: 0, to: 6, by: 2).map { UInt8(String(chars[$0...$0 + 1]), radix: 16)! }
            let material = try TVIdentity.rsaComponents(identity.publicKey) + TVIdentity.rsaComponents(serverKey) + Data(bytes.dropFirst())
            let digest = Data(SHA256.hash(data: material))
            guard digest.first == bytes.first else { status = "Code incorrect. Vérifie les 6 caractères affichés sur la TV."; return }
            needsCode = false; phase = 4
            status = "Validation de l’association…"
            send(TVWire.pairing(40, TVWire.data(1, digest)))
            armTimeout(12, "La TV n’a pas confirmé le code. Relance l’association.")
        } catch { fail(error.localizedDescription) }
    }

    func press(_ code: UInt64) {
        guard ready, features & 2 != 0 else { return }
        send(TVWire.data(10, TVWire.int(1, code) + TVWire.int(2, 3))) // SHORT: no stuck key on disconnect
    }

    /// Some TV applications handle a real down/up pair but ignore the SHORT shortcut.
    func pressCompatibility(_ code: UInt64) {
        guard ready, features & 2 != 0, !heldKeys.contains(code) else { return }
        let token = attempt
        heldKeys.insert(code)
        send(TVWire.data(10, TVWire.int(1, code) + TVWire.int(2, 1)))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, self.attempt == token, self.heldKeys.remove(code) != nil else { return }
            self.send(TVWire.data(10, TVWire.int(1, code) + TVWire.int(2, 2)))
        }
    }

    func showSources() {
        if !openTVHelper("sources") {
            pressCompatibility(178)
            status = "Commande Source envoyée. Cette TV ne permet pas l’ouverture du sélecteur TCL Mirror à distance."
        }
    }

    func showProgrammeInfo() {
        pressCompatibility(165)
        status = "Commande Infos envoyée. Les informations disponibles dépendent du programme ou de l’application affichée sur la TV."
    }

    func showTVInformation() {
        if !openTVHelper("info") {
            status = "Cette TV ne permet pas d’ouvrir les informations TCL Mirror à distance. Dans le récepteur TCL Mirror, utilise le bouton Infos."
        }
    }

    @discardableResult private func openTVHelper(_ action: String) -> Bool {
        guard ready, features & 512 != 0 else { return false }
        send(TVWire.data(90, TVWire.string(1, "tclmirror://remote/" + action)))
        status = action == "sources"
            ? "Ouverture des entrées TV… La nouvelle application TCL Mirror doit aussi être installée sur la télévision."
            : "Ouverture des informations TCL Mirror sur la TV…"
        return true
    }

    func sleepTelevision() {
        guard ready else { return }
        guard televisionIsOn != false else { status = "La TV indique qu’elle est déjà en veille."; return }
        // POWER is accepted by more TV firmwares than SLEEP. Never send it twice:
        // this is a toggle, and a delayed retry could wake the television again.
        press(26)
        status = "Commande de veille envoyée."
    }

    func wakeTelevision() {
        guard ready else { return }
        if televisionIsOn == false { press(26) } else { press(224) }
        status = "Commande de réveil envoyée."
    }

    func disconnect() {
        // Flush the UP of a compatibility press before closing. If the network
        // is already lost the release cannot be guaranteed; never keep a socket
        // alive indefinitely while the app goes to the background.
        let closing = connection
        var releases = Data()
        for code in heldKeys {
            let payload = TVWire.data(10, TVWire.int(1, code) + TVWire.int(2, 2))
            releases.append(TVWire.varint(UInt64(payload.count)) + payload)
        }
        heldKeys.removeAll()
        attempt = UUID(); timeout?.cancel(); timeout = nil
        connection = nil
        closing?.stateUpdateHandler = nil
        if let closing = closing, !releases.isEmpty {
            closing.send(content: releases, contentContext: .finalMessage, isComplete: true,
                         completion: .contentProcessed { _ in closing.cancel() })
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { closing.cancel() }
        } else { closing?.cancel() }
        ready = false; busy = false; needsCode = false; peerCertificate = nil
        televisionIsOn = nil; televisionModel = ""
        framer = TVWire.Framer(); features = 0; phase = 0; pendingWrites = 0
        status = "Télécommande déconnectée."
    }

    func forget(host: String) {
        disconnect()
        do { try TVPeerStore.delete(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()); status = "Association locale oubliée. Un nouveau code TV sera nécessaire." }
        catch { status = error.localizedDescription }
    }

    private func receive(_ connection: NWConnection, token: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, complete, error in
            guard let self = self, self.attempt == token else { return }
            do {
                if let data = data {
                    for message in try self.framer.append(data) {
                        try self.handle(message)
                        guard self.attempt == token else { return }
                    }
                }
                if let error = error { throw error }
                if complete { self.fail("Connexion fermée par la TV. Appuie sur Connecter pour réessayer."); return }
                self.receive(connection, token: token)
            } catch { self.fail(error.localizedDescription) }
        }
    }

    private func handle(_ message: Data) throws {
        let fields = try TVWire.fields(message)
        if pairing {
            guard fields.first(where: { $0.number == 2 })?.integer == 200 else {
                throw TVRemoteError.message("Association refusée par la TV. Relance l’association.")
            }
            let encoding = TVWire.int(1, 3) + TVWire.int(2, 6)
            if fields.contains(where: { $0.number == 11 }), phase == 1 {
                phase = 2
                send(TVWire.pairing(20, TVWire.data(1, encoding) + TVWire.int(3, 1)))
            } else if fields.contains(where: { $0.number == 20 }), phase == 2 {
                phase = 3
                send(TVWire.pairing(30, TVWire.data(1, encoding) + TVWire.int(2, 1)))
            } else if fields.contains(where: { $0.number == 31 }), phase == 3 {
                needsCode = true; status = "Entre le code à 6 caractères affiché sur la télévision."
                armTimeout(120, "Association expirée. Appuie à nouveau sur Associer avec un code TV.")
            } else if fields.contains(where: { $0.number == 41 }), phase == 4, let certificate = peerCertificate {
                try TVPeerStore.save(selectedHost, fingerprint: Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)))
                connect(host: selectedHost, pair: false)
            } else { throw TVRemoteError.message("Réponse d’association inattendue. Réessaie.") }
            return
        }
        for field in fields {
            switch field.number {
            case 1:
                let config = try TVWire.fields(field.bytes)
                features = (config.first(where: { $0.number == 1 })?.integer ?? 0) & 611 // PING, KEY, POWER, VOLUME, APP_LINK
                if let info = config.first(where: { $0.number == 2 }) {
                    let details = try TVWire.fields(info.bytes)
                    let model = details.first(where: { $0.number == 1 }).flatMap { String(data: $0.bytes, encoding: .utf8) } ?? ""
                    let vendor = details.first(where: { $0.number == 2 }).flatMap { String(data: $0.bytes, encoding: .utf8) } ?? ""
                    televisionModel = [vendor, model].filter { !$0.isEmpty }.joined(separator: " ")
                }
                guard features & 2 != 0 else { throw TVRemoteError.message("Cette TV n’accepte pas les touches Android TV Remote v2.") }
                let device = TVWire.string(1, "iPhone") + TVWire.string(2, "TCL Mirror") + TVWire.int(3, 1)
                    + TVWire.string(4, "1") + TVWire.string(5, "local.tclmirror.sender") + TVWire.string(6, "0.3.0")
                send(TVWire.data(1, TVWire.int(1, features) + TVWire.data(2, device)))
            case 2: send(TVWire.data(2, TVWire.int(1, features)))
            case 8:
                let ping = try TVWire.fields(field.bytes).first(where: { $0.number == 1 })?.integer ?? 0
                send(TVWire.data(9, TVWire.int(1, ping)))
            case 40:
                guard features & 2 != 0 else { throw TVRemoteError.message("Initialisation TV incomplète.") }
                televisionIsOn = (try TVWire.fields(field.bytes).first(where: { $0.number == 1 })?.integer ?? 0) != 0
                ready = true; busy = false
                status = televisionIsOn == true ? "Télécommande connectée à \(selectedHost)." : "TV en veille · télécommande connectée."
            case 3:
                guard ready else { throw TVRemoteError.message("La TV a refusé l’initialisation de la télécommande.") }
                status = "Cette commande a été refusée par la TV. Pour Source et les informations TCL Mirror, installe aussi la nouvelle application TV."
            default: break // Volume and other optional notifications do not require a reply.
            }
        }
        if ready { armTimeout(20, "La TV ne répond plus. Appuie sur Connecter pour réessayer.") }
    }

    private func send(_ payload: Data) {
        guard let connection = connection, pendingWrites < 64 else { return }
        let token = attempt; pendingWrites += 1
        connection.send(content: TVWire.varint(UInt64(payload.count)) + payload, completion: .contentProcessed { [weak self] error in
            guard let self = self, self.attempt == token else { return }
            self.pendingWrites -= 1
            if let error = error { self.fail("Envoi impossible : \(error.localizedDescription)") }
        })
    }
    private func armTimeout(_ seconds: Double, _ message: String) {
        timeout?.cancel()
        let token = attempt
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.attempt == token else { return }; self.fail(message)
        }
        timeout = work; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func fail(_ message: String) { disconnect(); status = message }
    deinit { timeout?.cancel(); connection?.cancel() }
}

private enum TVPeerStore {
    private static func query(_ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.tclmirror.androidtv.peers.v1", kSecAttrAccount as String: host]
    }
    static func read(_ host: String) throws -> Data? {
        var q = query(host); q[kSecReturnData as String] = true
        var item: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw TVRemoteError.message("Association inaccessible dans le trousseau.") }
        return data
    }
    static func save(_ host: String, fingerprint: Data) throws {
        let values: [String: Any] = [kSecValueData as String: fingerprint,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(host) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(host).merging(values, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TVRemoteError.message("Impossible de mémoriser l’association TV.") }
    }
    static func delete(_ host: String) throws {
        let status = SecItemDelete(query(host) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TVRemoteError.message("Impossible d’oublier l’association TV.") }
    }
}
