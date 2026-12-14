import Foundation
import CryptoKit
import SRP

/// Advertised only inside the authenticated pairing acknowledgement.
struct ReceiverCapabilities: Decodable {
    let protocolVersion: Int
    let modes: [String]
    let maxWidth: Int
    let maxHeight: Int
    let maxFPS: Int

    private enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case modes, maxWidth, maxHeight, maxFPS
    }

    func supports(longEdge: Int, fps: Int) -> Bool {
        let prefix: String
        switch longEdge {
        case 1280: prefix = "720p"
        case 1920: prefix = "1080p"
        case 3840: prefix = "2160p"
        default: return false
        }
        guard fps == 30 || fps == 60, fps <= maxFPS else { return false }
        return modes.contains(prefix + String(fps))
    }

    static func decode(_ data: Data) throws -> ReceiverCapabilities {
        guard !data.isEmpty, data.count <= 8192 else { throw MirrorPairingError.invalidCapabilities }
        let value = try JSONDecoder().decode(ReceiverCapabilities.self, from: data)
        let allowed: Set<String> = ["720p30", "720p60", "1080p30", "1080p60", "2160p30", "2160p60"]
        guard value.protocolVersion == 2,
              !value.modes.isEmpty, value.modes.count <= allowed.count,
              Set(value.modes).isSubset(of: allowed),
              (128...8192).contains(value.maxWidth),
              (128...8192).contains(value.maxHeight),
              (1...60).contains(value.maxFPS) else {
            throw MirrorPairingError.invalidCapabilities
        }
        return value
    }
}

enum MirrorPairingError: LocalizedError {
    case invalidCode
    case incompatibleVersion
    case invalidServerKey
    case invalidCapabilities

    var errorDescription: String? {
        switch self {
        case .invalidCode:
            return "Saisis les 4 chiffres du code de recopie affiché sur la TV."
        case .incompatibleVersion:
            return "Cette version TV ne prend pas en charge le code à 4 chiffres. Installe la nouvelle APK TCL Mirror sur la TV."
        case .invalidServerKey:
            return "La réponse d’association de la TV est invalide. Relance TCL Mirror sur la TV."
        case .invalidCapabilities:
            return "La TV n’a pas confirmé de format vidéo compatible. Mets à jour les deux applications TCL Mirror."
        }
    }
}

/// SRP-6a uses the short PIN only for authentication, never as the media key.
/// Interoperability: swift-srp 2.4.1, SHA-256, RFC 5054 N2048, padded g in M1.
final class MirrorPairing {
    static let magic = Data("TCLM2SRP".utf8)
    static let greetingLength = 296
    static let publicKeyLength = 256
    static let proofLength = 32
    static let username = "TCLMirror"

    let challenge: Data
    let clientResponse: Data
    let trafficKey: SymmetricKey

    private let client: SRPClient<CryptoKit.SHA256>
    private let keys: SRPKeyPair
    private let sharedSecret: SRPKey
    private let clientProof: [UInt8]

    static func validCode(_ code: String) -> Bool {
        let bytes = Array(code.utf8)
        return bytes.count == 4 && bytes.allSatisfy { (48...57).contains($0) }
    }

    init(greeting: Data, code: String) throws {
        guard Self.validCode(code) else { throw MirrorPairingError.invalidCode }
        guard greeting.count == Self.greetingLength,
              Data(greeting.prefix(Self.magic.count)) == Self.magic else {
            throw MirrorPairingError.incompatibleVersion
        }
        let bytes = Array(greeting)
        let salt = Array(bytes[8..<24])
        let serverBytes = Array(bytes[24..<280])
        let configuration = SRPConfiguration<CryptoKit.SHA256>(.N2048, padGeneratorForProof: true)
        // The wire format is canonical: one unsigned, big-endian 256-byte B.
        guard serverBytes.contains(where: { $0 != 0 }),
              serverBytes.lexicographicallyPrecedes(configuration.N.bytes) else {
            throw MirrorPairingError.invalidServerKey
        }
        let client = SRPClient(configuration: configuration)
        let keys = client.generateKeys()
        let serverKey = SRPKey(serverBytes, padding: Self.publicKeyLength)
        let secret = try client.calculateSharedSecret(
            username: Self.username,
            password: code,
            salt: salt,
            clientKeys: keys,
            serverPublicKey: serverKey
        )
        let proof = client.calculateClientProof(
            username: Self.username,
            salt: salt,
            clientPublicKey: keys.public,
            serverPublicKey: serverKey,
            sharedSecret: secret
        )
        let publicBytes = keys.public.with(padding: Self.publicKeyLength).bytes
        let transcriptSalt = Data(SHA256.hash(data: greeting + Data(publicBytes)))
        let mediaKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret.with(padding: Self.publicKeyLength).bytes),
            salt: transcriptSalt,
            info: Data("TCLM2 traffic key".utf8),
            outputByteCount: 32
        )
        self.client = client
        self.keys = keys
        self.sharedSecret = secret
        self.clientProof = proof
        self.challenge = Data(bytes[280..<296])
        self.clientResponse = Data(publicBytes + proof)
        self.trafficKey = mediaKey
    }

    func verifyServerProof(_ proof: Data) throws {
        guard proof.count == Self.proofLength else { throw MirrorPairingError.invalidServerKey }
        try client.verifyServerProof(
            serverProof: Array(proof),
            clientProof: clientProof,
            clientPublicKey: keys.public,
            sharedSecret: sharedSecret
        )
    }
}
