import Foundation
import Network
import CryptoKit

extension Data {
    mutating func u32(_ value: UInt32) { var v = value.bigEndian; Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) } }
    mutating func u64(_ value: UInt64) { var v = value.bigEndian; Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) } }
}

/// A bounded encrypted TCP stream. Mutable connection state belongs to queue.
final class Transport {
    let queue = DispatchQueue(label: "mirror.transport", qos: .userInteractive)
    private let maxPacket = 4 * 1024 * 1024
    private let maxPending = 4 * 1024 * 1024 + 4
    private var connection: NWConnection?
    private var key: SymmetricKey?
    private var pairing: MirrorPairing?
    private var challenge = Data()
    private var sequence: UInt64 = 0
    private var incomingSequence: UInt64 = 0
    private var pending = 0
    private var ready = false
    private var generation = UUID()
    private var heartbeat: DispatchSourceTimer?
    var onReady: ((ReceiverCapabilities) -> Void)?
    var onError: ((String) -> Void)?

    private final class ExactRead {
        let count: Int
        var data = Data()
        init(_ count: Int) { self.count = count; data.reserveCapacity(count) }
    }

    private struct Packet {
        let type: UInt8
        let pts: UInt64
        let payload: Data
    }

    func connect(endpoint: NWEndpoint, code: String) {
        let pin = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MirrorPairing.validCode(pin) else {
            onError?(MirrorPairingError.invalidCode.localizedDescription)
            return
        }
        queue.async { [self] in
            closeInternal()
            let token = generation
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let conn = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp))
            connection = conn
            conn.stateUpdateHandler = { [weak self] state in
                guard let self = self, self.generation == token else { return }
                switch state {
                case .ready: self.readGreeting(code: pin)
                case .failed(let error): self.fail("Connexion à la TV impossible : " + error.localizedDescription)
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self = self, self.generation == token, !self.ready else { return }
                self.fail("L’association a expiré. Vérifie que la nouvelle application TCL Mirror est ouverte sur la TV, puis saisis son code à 4 chiffres.")
            }
        }
    }

    private func readGreeting(code: String) {
        // Read the version first, so an older APK fails clearly instead of waiting.
        readExact(MirrorPairing.magic.count) { [self] magic in
            guard magic == MirrorPairing.magic else {
                fail(MirrorPairingError.incompatibleVersion.localizedDescription)
                return
            }
            readExact(MirrorPairing.greetingLength - magic.count) { [self] rest in
                do {
                    let pairing = try MirrorPairing(greeting: magic + rest, code: code)
                    self.pairing = pairing
                    self.challenge = pairing.challenge
                    self.sendRaw(pairing.clientResponse) { [self] in
                        self.readExact(MirrorPairing.proofLength) { [self] proof in
                            do {
                                try pairing.verifyServerProof(proof)
                                self.key = pairing.trafficKey
                                self.pairing = nil
                                self.sendInternal(type: 1, pts: 0, payload: self.challenge)
                                guard self.connection != nil else { return }
                                self.readAck()
                            } catch {
                                self.fail("Le code de recopie est incorrect ou la TV n’a pas pu être authentifiée. Relis les 4 chiffres affichés sur la TV.")
                            }
                        }
                    }
                } catch {
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    private func sendRaw(_ data: Data, done: @escaping () -> Void) {
        guard let connection = connection else { return }
        let token = generation
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self = self, self.generation == token else { return }
            if let error = error { self.fail(error.localizedDescription); return }
            done()
        })
    }

    private func readExact(_ count: Int, done: @escaping (Data) -> Void) {
        guard count > 0, count <= maxPacket else { fail("Taille de réponse TV invalide."); return }
        readChunk(ExactRead(count), token: generation, done: done)
    }

    private func readChunk(_ request: ExactRead, token: UUID, done: @escaping (Data) -> Void) {
        guard generation == token, let connection = connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: request.count - request.data.count) { [weak self] data, _, complete, error in
            guard let self = self, self.generation == token else { return }
            guard error == nil, let data = data, !data.isEmpty else {
                let message = self.pairing == nil
                    ? "La connexion à la télévision a été interrompue."
                    : "La TV a refusé ou interrompu l’association. Relis son code à 4 chiffres ; après plusieurs erreurs, attends 30 secondes."
                self.fail(message)
                return
            }
            request.data.append(data)
            if request.data.count == request.count { done(request.data); return }
            guard !complete else { self.fail("La TV a envoyé une réponse incomplète."); return }
            self.readChunk(request, token: token, done: done)
        }
    }

    private func readPacket(maxLength: Int, done: @escaping (Packet) -> Void) {
        readExact(4) { [self] header in
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length >= 45, length <= maxLength, length <= maxPacket else {
                fail("Réponse chiffrée de la TV invalide.")
                return
            }
            readExact(length) { [self] box in
                do {
                    guard let key = self.key else { return }
                    let plain = try AES.GCM.open(
                        AES.GCM.SealedBox(combined: box),
                        using: key,
                        authenticating: Data("TCLM2-TV".utf8) + self.challenge
                    )
                    guard plain.count >= 17 else { throw MirrorPairingError.invalidServerKey }
                    let incoming = plain.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                    guard incoming == self.incomingSequence, self.incomingSequence < UInt64.max else {
                        throw MirrorPairingError.invalidServerKey
                    }
                    self.incomingSequence += 1
                    let pts = plain[9..<17].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                    done(Packet(type: plain[8], pts: pts, payload: Data(plain.dropFirst(17))))
                } catch {
                    fail("La réponse de la TV n’a pas pu être authentifiée.")
                }
            }
        }
    }

    private func readAck() {
        readPacket(maxLength: 45 + 16 + 8192) { [self] packet in
            if packet.type == 6 { fail(receiverError(packet.payload)); return }
            guard packet.type == 1, packet.pts == 0,
                  packet.payload.count > 16,
                  Data(packet.payload.prefix(16)) == challenge else {
                fail("L’association n’a pas été confirmée par la TV.")
                return
            }
            do {
                let capabilities = try ReceiverCapabilities.decode(Data(packet.payload.dropFirst(16)))
                ready = true
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + 3, repeating: 3)
                timer.setEventHandler { [weak self] in self?.sendInternal(type: 5, pts: 0, payload: Data()) }
                timer.resume()
                heartbeat = timer
                onReady?(capabilities)
                readServerEvents()
            } catch {
                fail(MirrorPairingError.invalidCapabilities.localizedDescription)
            }
        }
    }

    private func readServerEvents() {
        guard ready else { return }
        readPacket(maxLength: 45 + 4096) { [self] packet in
            if packet.type == 6 { fail(receiverError(packet.payload)); return }
            guard packet.type == 5, packet.payload.isEmpty else {
                fail("La TV a envoyé un message de session inconnu.")
                return
            }
            readServerEvents()
        }
    }

    private func receiverError(_ payload: Data) -> String {
        guard payload.count <= 4096, let text = String(data: payload, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "La TV ne peut pas lire ce format. Essaie 1080p à 30 images/s."
        }
        return "TV : " + text
    }

    // Called only by the independent serial capture sample queue, before
    // submitting a raw frame to VideoToolbox. Leave room for audio, in-flight
    // encoder callbacks and the next keyframe. Never drop an already encoded
    // inter-frame packet, which could break the receiver's reference chain.
    func canAcceptRawVideoFrame() -> Bool {
        queue.sync { ready && pending <= maxPending / 4 }
    }

    func send(type: UInt8, pts: UInt64, payload: Data) {
        queue.async { if self.ready { self.sendInternal(type: type, pts: pts, payload: payload) } }
    }

    private func sendInternal(type: UInt8, pts: UInt64, payload: Data) {
        guard let connection = connection, let key = key else { return }
        guard payload.count <= maxPacket - 45, sequence < UInt64.max else {
            fail("Image trop volumineuse. Essaie le profil 1080p.")
            return
        }
        do {
            var plain = Data()
            plain.u64(sequence)
            sequence += 1
            plain.append(type)
            plain.u64(pts)
            plain.append(payload)
            let sealed = try AES.GCM.seal(plain, using: key, authenticating: Data("TCLM2-iOS".utf8) + challenge)
            guard let box = sealed.combined, box.count <= maxPacket else { fail("Image trop volumineuse."); return }
            var packet = Data()
            packet.u32(UInt32(box.count))
            packet.append(box)
            guard pending + packet.count <= maxPending else {
                fail("Le réseau n’arrive pas à suivre. Essaie 1080p ou 30 images/s.")
                return
            }
            pending += packet.count
            let token = generation
            let size = packet.count
            connection.send(content: packet, completion: .contentProcessed { [weak self] error in
                guard let self = self, self.generation == token else { return }
                self.pending -= size
                if let error = error { self.fail(error.localizedDescription) }
            })
        } catch { fail(error.localizedDescription) }
    }

    private func fail(_ message: String) {
        closeInternal()
        onError?(message)
    }

    private func closeInternal() {
        generation = UUID()
        ready = false
        heartbeat?.cancel()
        heartbeat = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        pairing = nil
        key = nil
        challenge = Data()
        sequence = 0
        incomingSequence = 0
        pending = 0
    }

    func close() { queue.async { self.closeInternal() } }
}
