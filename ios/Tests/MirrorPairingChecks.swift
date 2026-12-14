import Foundation
import CryptoKit
import SRP

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

/// Run only on the approved macOS build runner:
/// swift run --package-path ios mirror-pairing-checks
@main struct MirrorPairingChecks {
    private static var checks = 0

    private static func check(_ condition: Bool, _ label: String) throws {
        if !condition { throw CheckFailure(description: "FAILED: " + label) }
        checks += 1
    }

    private static func rejects(_ label: String, _ operation: () throws -> Void) throws {
        var rejected = false
        do { try operation() } catch { rejected = true }
        try check(rejected, label)
    }

    private static func hex(_ text: String) -> Data {
        let characters = Array(text.filter { !$0.isWhitespace })
        precondition(characters.count.isMultiple(of: 2), "Invalid fixture")
        var data = Data()
        for index in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(characters[index...index + 1]), radix: 16) else {
                preconditionFailure("Invalid fixture")
            }
            data.append(byte)
        }
        return data
    }

    /// Independent RFC 5869 one-block expansion, compared with fixed Python/Java
    /// output and the production CryptoKit HKDF call.
    private static func trafficKey(sharedSecret: Data, greeting: Data, clientPublic: Data) -> Data {
        let salt = Data(SHA256.hash(data: greeting + clientPublic))
        let extracted = Data(HMAC<SHA256>.authenticationCode(
            for: sharedSecret,
            using: SymmetricKey(data: salt)
        ))
        return Data(HMAC<SHA256>.authenticationCode(
            for: Data("TCLM2 traffic key".utf8) + Data([1]),
            using: SymmetricKey(data: extracted)
        ))
    }

    static func main() throws {
        let configuration = SRPConfiguration<CryptoKit.SHA256>(.N2048, padGeneratorForProof: true)
        let client = SRPClient(configuration: configuration)
        let server = SRPServer(configuration: configuration)
        let salt = hex(Fixture.salt)
        let nonce = hex(Fixture.nonce)
        let publicA = hex(Fixture.clientPublic)
        let publicB = hex(Fixture.serverPublic)
        let clientKeys = SRPKeyPair(
            public: SRPKey(publicA, padding: 256),
            private: SRPKey(hex(Fixture.clientPrivate))
        )
        let serverKeys = SRPKeyPair(
            public: SRPKey(publicB, padding: 256),
            private: SRPKey(hex(Fixture.serverPrivate))
        )
        let greeting = Data("TCLM2SRP".utf8) + salt + publicB + nonce
        try check(publicA.count == 256 && publicA.first == 0 && salt.first == 0, "leading-zero interoperability fixture")

        // Fixed results generated independently with Python integers/hashlib,
        // then verified by the Android Java implementation.
        let shared = try client.calculateSharedSecret(
            username: "TCLMirror", password: "0007", salt: Array(salt),
            clientKeys: clientKeys, serverPublicKey: serverKeys.public
        )
        let sharedBytes = Data(shared.with(padding: 256).bytes)
        try check(sharedBytes == hex(Fixture.sharedSecret), "SRP client shared secret")
        try check(Data(SHA256.hash(data: sharedBytes)) == hex(Fixture.hashSharedSecret), "SRP padded S digest")
        let m1 = client.calculateClientProof(
            username: "TCLMirror", salt: Array(salt),
            clientPublicKey: clientKeys.public, serverPublicKey: serverKeys.public,
            sharedSecret: shared
        )
        try check(Data(m1) == hex(Fixture.clientProof), "M1 matches Java/Python vector")
        let m2 = client.calculateServerProof(
            clientPublicKey: clientKeys.public, clientProof: m1, sharedSecret: shared
        )
        try check(Data(m2) == hex(Fixture.serverProof), "M2 matches Java/Python vector")
        try client.verifyServerProof(
            serverProof: Array(hex(Fixture.serverProof)), clientProof: m1,
            clientPublicKey: clientKeys.public, sharedSecret: shared
        )
        let verifier = SRPKey(
            client.generatePasswordVerifier(username: "TCLMirror", password: "0007", salt: Array(salt)).bytes,
            padding: 256
        )
        let serverShared = try server.calculateSharedSecret(
            clientPublicKey: clientKeys.public, serverKeys: serverKeys, verifier: verifier
        )
        try check(Data(serverShared.with(padding: 256).bytes) == hex(Fixture.sharedSecret), "SRP server shared secret")
        let verifiedM2 = try server.verifyClientProof(
            proof: Array(hex(Fixture.clientProof)), username: "TCLMirror", salt: Array(salt),
            clientPublicKey: clientKeys.public, serverPublicKey: serverKeys.public,
            sharedSecret: serverShared
        )
        try check(Data(verifiedM2) == hex(Fixture.serverProof), "server verifies fixed M1")
        try check(Data(SHA256.hash(data: greeting + publicA)) == hex(Fixture.transcriptSalt), "transcript binding")
        try check(
            trafficKey(sharedSecret: sharedBytes, greeting: greeting, clientPublic: publicA) == hex(Fixture.trafficKey),
            "HKDF matches Java/Python vector"
        )

        // Exercise the real app helper with its fresh random client key. The
        // fixed server knows only its verifier and private key, as on Android.
        let pairing = try MirrorPairing(greeting: greeting, code: "0007")
        try check(pairing.challenge == nonce && pairing.clientResponse.count == 288, "production greeting and response framing")
        let currentA = Data(pairing.clientResponse.prefix(256))
        let currentPublic = SRPKey(currentA, padding: 256)
        let currentSecret = try server.calculateSharedSecret(
            clientPublicKey: currentPublic, serverKeys: serverKeys, verifier: verifier
        )
        let currentM2 = try server.verifyClientProof(
            proof: Array(pairing.clientResponse.suffix(32)), username: "TCLMirror", salt: Array(salt),
            clientPublicKey: currentPublic, serverPublicKey: serverKeys.public,
            sharedSecret: currentSecret
        )
        try pairing.verifyServerProof(Data(currentM2))
        let actualKey = pairing.trafficKey.withUnsafeBytes { Data($0) }
        try check(actualKey == trafficKey(
            sharedSecret: Data(currentSecret.with(padding: 256).bytes),
            greeting: greeting, clientPublic: currentA
        ), "production traffic key agrees with server")
        var alteredProof = Data(currentM2)
        alteredProof[0] ^= 1
        try rejects("altered server proof") { try pairing.verifyServerProof(alteredProof) }
        try rejects("truncated server proof") { try pairing.verifyServerProof(Data(currentM2.dropLast())) }

        let wrongPin = try MirrorPairing(greeting: greeting, code: "0008")
        let wrongPublic = SRPKey(Data(wrongPin.clientResponse.prefix(256)), padding: 256)
        let wrongServerSecret = try server.calculateSharedSecret(
            clientPublicKey: wrongPublic, serverKeys: serverKeys, verifier: verifier
        )
        try rejects("incorrect four-digit PIN") {
            _ = try server.verifyClientProof(
                proof: Array(wrongPin.clientResponse.suffix(32)), username: "TCLMirror", salt: Array(salt),
                clientPublicKey: wrongPublic, serverPublicKey: serverKeys.public,
                sharedSecret: wrongServerSecret
            )
        }

        // Do not normalize non-ASCII digits or discard leading zeros in a PIN.
        for invalid in ["", "7", "123", "12345", "12a4", "１２３４", "12 3"] {
            try rejects("invalid PIN \(invalid.debugDescription)") {
                _ = try MirrorPairing(greeting: greeting, code: invalid)
            }
        }
        var oldVersion = greeting
        oldVersion[4] = UInt8(ascii: "1")
        try rejects("old protocol version") { _ = try MirrorPairing(greeting: oldVersion, code: "0007") }
        try rejects("truncated greeting") { _ = try MirrorPairing(greeting: Data(greeting.dropLast()), code: "0007") }
        var zeroB = greeting
        zeroB.replaceSubrange(24..<280, with: [UInt8](repeating: 0, count: 256))
        try rejects("zero server public value") { _ = try MirrorPairing(greeting: zeroB, code: "0007") }
        var modulusB = greeting
        modulusB.replaceSubrange(24..<280, with: configuration.N.bytes)
        try rejects("noncanonical server public value N") { _ = try MirrorPairing(greeting: modulusB, code: "0007") }

        let capabilities: [String: Any] = [
            "protocol": 2, "modes": ["720p30", "1080p60", "2160p30"],
            "maxWidth": 3840, "maxHeight": 2160, "maxFPS": 60
        ]
        let validCaps = try ReceiverCapabilities.decode(JSONSerialization.data(withJSONObject: capabilities))
        try check(validCaps.supports(longEdge: 1920, fps: 60), "announced 1080p60")
        try check(validCaps.supports(longEdge: 3840, fps: 30), "announced 4K30")
        try check(!validCaps.supports(longEdge: 3840, fps: 60), "unannounced 4K60 is unavailable")
        try check(!validCaps.supports(longEdge: 1280, fps: 120), "unavailable frame rate")
        let invalidFields: [(String, Any)] = [
            ("protocol", 1), ("modes", [String]()), ("modes", ["4320p60"]),
            ("maxWidth", 9000), ("maxHeight", 0), ("maxFPS", 120)
        ]
        for (field, value) in invalidFields {
            var changed = capabilities
            changed[field] = value
            try rejects("invalid receiver capability \(field)") {
                _ = try ReceiverCapabilities.decode(JSONSerialization.data(withJSONObject: changed))
            }
        }
        var incomplete = capabilities
        incomplete.removeValue(forKey: "maxHeight")
        try rejects("missing receiver capability") {
            _ = try ReceiverCapabilities.decode(JSONSerialization.data(withJSONObject: incomplete))
        }
        try rejects("oversized capability response") {
            _ = try ReceiverCapabilities.decode(Data(repeating: 32, count: 8193))
        }
        print("Mirror pairing checks passed: \(checks) checks, independent vectors, live key agreement and malformed input.")
    }
}

// Public synthetic fixture only: these values are never used by the app.
private enum Fixture {
    static let salt = "000102030405060708090a0b0c0d0e0f"
    static let nonce = "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"
    static let clientPrivate = "04a29366c363b05a6f7f27cea81df936e27a99da6c0d39ab24653d8a91fb5a36"
    static let serverPrivate = "147d123452704c4a2f130a7e23c5a2a8d487b4fcea1cc54aec8f151dd44e6319"
    static let clientPublic = """
        00bfb726b6aabb315c8b3c41154332312026558923822e467a6e08604e77b2cf
        e3f6b5fcf55bb22e298df717c4deca4350e5babfcfc74a96075a68e1e48ee0f4
        d1ffb04fca245cc5fad6e7cc4a711716d1be151e7d2be26b14cd735aa973c695
        eb193a3d770d3aaebfcc154b84ddc9a8ddd78b925eccdc6fb99d8d29e3836590
        9a6ea56ca23c87d20e73f8322a7de1bd1843c5f90cd981c16b244fc1665bc21b
        6ca6e237168922edaef08adf2cea3eb92eac4f69db8c542202368a480a3977cd
        ae5fa92d51d9b9443fbbf3ae768b9e46a5b4ea46c404b00010292e15cd0b7dab
        00014b54ed10cc4e6f2a2e2369273d578ef65381d40864fc236649803faed933
        """
    static let serverPublic = """
        049aeeb6e13332f1fb7cb9daeabffc2c8afcc5d90febd2c634e034a9d7d52bd0
        588edfbae4a266d773e5d5edf0082bbc31543773fd218949f593de04bb2171b8
        19678d481d0dee070025951c0ba130e6f45d3499bcaa91fb3068830c1a969604
        1e1765fe9b6ba723b5192c4e0048ec868bf22a42c3e02883a62102565d24f5bf
        24e6ef39e384d27a970421e8ed344a761a0b531bb7a42ddda01fc63f616078eb
        94dfe4585235b1188ad2b46614f5078dfe51dd97d3878dc48c5c973009c34103
        961ff868e732dd10b48a0858a7263b72a779630ddf138a53fa582fef10e7e25c
        bd4472fba0fd1264146c74eb19f0de6897cf866ef3b584bd12443ed1056424f9
        """
    static let sharedSecret = """
        2e979dbe70f0768bf8f3c2f48feaebe6f3e1579b40e4654bb91bd3211a35b1ee
        5acc8c0d8d626ec264f45ced1d6a5f3f85dcac7776ddfd05062fa6d55b7da383
        c0a988d84a49cc91c8a0bc8775967f2e8174f7860938cc7a5e4ba790a42bccbf
        deb43a63d51d99324fc4ec3e16c28c291fa2af10826a25ac208813b27d317040
        00f7a6ec93bd6895d08da80dd19e77f3f12888a44fdcfe3be5f61b66197dae9c
        cfffd67c284d8d8963d6506285675f4c41c394978ea26a6fb68f34ea6c2af4f9
        ba7943270c98bdbfd9d0f1425d39188f9126c889c21c921deef743d75325a058
        a81c6caa00bc73f2ded7b608107caafa2fd16c9bea067776a7d5f6ed9f955ad2
        """
    static let hashSharedSecret = "6ffe23c57cdcc896edff9d9898b9dabe910300141c9a106157c16aef3e7e61ec"
    static let clientProof = "dd097a6ecc42064ad05aafd74c57184e442b9b67f83a8dad0f0dc7bde8c71c2a"
    static let serverProof = "4ed6bec408dae7ec2861ab8d2befb99bf9ea1a1f638e580efe969627604d7626"
    static let transcriptSalt = "f3a8a879817ce3ebf8ac4bf7f412da9ef83c58e690de33b4af398fe061b7e497"
    static let trafficKey = "3812e226a2458be77237766f188780e87b70f5074e62c853fbead2e4ee16fd42"
}
