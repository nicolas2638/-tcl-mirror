import Foundation
import Security

// Each installation creates its own RSA key and self-signed client certificate.
// No shared private key, bundled certificate, server or paid Apple entitlement.
struct TVIdentity {
    let identity: SecIdentity
    let publicKey: SecKey
    private static let label = "local.tclmirror.androidtv.identity.v1"
    private static let tag = Data("local.tclmirror.androidtv.rsa.v1".utf8)

    static func loadOrCreate() throws -> TVIdentity {
        if let existing = load() { return existing }
        let query: [String: Any] = [kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag, kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        let key: SecKey
        if status == errSecSuccess, let item = item {
            key = item as! SecKey
        } else {
            guard status == errSecItemNotFound else { throw failure(status) }
            var error: Unmanaged<CFError>?
            let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                kSecAttrKeySizeInBits as String: 2048,
                kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true,
                    kSecAttrApplicationTag as String: tag,
                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]]
            guard let created = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
                throw TVRemoteError.message("Impossible de créer la clé de télécommande.")
            }
            key = created
        }
        guard let publicKey = SecKeyCopyPublicKey(key),
              let publicBytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            throw TVRemoteError.message("Clé publique indisponible.")
        }
        let algorithm = DER.sequence(DER.oid([0x2a,0x86,0x48,0x86,0xf7,0x0d,1,1,11]) + DER.node(5, Data()))
        let rsaAlgorithm = DER.sequence(DER.oid([0x2a,0x86,0x48,0x86,0xf7,0x0d,1,1,1]) + DER.node(5, Data()))
        let name = DER.sequence(DER.node(0x31, DER.sequence(DER.oid([0x55,4,3]) + DER.node(0x0c, Data("TCL Mirror Remote".utf8)))))
        var random = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            throw TVRemoteError.message("Génération aléatoire indisponible.")
        }
        random[0] = (random[0] & 0x7f) | 1
        let now = Date()
        let validity = DER.sequence(DER.time(now.addingTimeInterval(-86400)) + DER.time(now.addingTimeInterval(10 * 365 * 86400)))
        // X.509 v1 is sufficient for a self-signed TLS client identity.
        let tbs = DER.sequence(DER.node(2, Data(random)) + algorithm + name + validity + name
            + DER.sequence(rsaAlgorithm + DER.node(3, Data([0]) + publicBytes)))
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, tbs as CFData, nil) as Data?,
              let certificate = SecCertificateCreateWithData(nil, DER.sequence(tbs + algorithm + DER.node(3, Data([0]) + signature)) as CFData) else {
            throw TVRemoteError.message("Création du certificat impossible.")
        }
        // Recover an interrupted first setup without deleting the installation's private key.
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label] as CFDictionary)
        let addStatus = SecItemAdd([kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate, kSecAttrLabel as String: label,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw failure(addStatus) }
        guard let result = load() else { throw TVRemoteError.message("Identité TLS introuvable dans le trousseau.") }
        return result
    }
    private static func load() -> TVIdentity? {
        var result: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: label, kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let result = result, CFGetTypeID(result) == SecIdentityGetTypeID() else { return nil }
        let identity = result as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate = certificate, let key = SecCertificateCopyKey(certificate) else { return nil }
        return TVIdentity(identity: identity, publicKey: key)
    }
    private static func failure(_ status: OSStatus) -> TVRemoteError {
        .message("Trousseau indisponible (\(status)). Déverrouille l’iPhone puis réessaie.")
    }
    static func rsaComponents(_ key: SecKey) throws -> Data {
        let attributes = SecKeyCopyAttributes(key) as? [String: Any]
        guard attributes?[kSecAttrKeyType as String] as? String == kSecAttrKeyTypeRSA as String,
              let data = SecKeyCopyExternalRepresentation(key, nil) as Data? else {
            throw TVRemoteError.message("La TV ne présente pas une clé RSA compatible.")
        }
        var index = 0
        let sequence = try DER.read(Array(data), &index, tag: 0x30)
        let bytes = Array(sequence); index = 0
        let modulus = try DER.read(bytes, &index, tag: 2)
        let exponent = try DER.read(bytes, &index, tag: 2)
        guard index == bytes.count else { throw TVRemoteError.message("Clé RSA invalide.") }
        return Data(modulus.drop(while: { $0 == 0 })) + Data(exponent.drop(while: { $0 == 0 }))
    }
}

private enum DER {
    static func node(_ tag: UInt8, _ body: Data) -> Data {
        var length = body.count
        var header = Data([tag])
        if length < 128 { header.append(UInt8(length)) }
        else {
            var bytes: [UInt8] = []
            while length > 0 { bytes.insert(UInt8(length & 255), at: 0); length >>= 8 }
            header.append(0x80 | UInt8(bytes.count)); header.append(contentsOf: bytes)
        }
        return header + body
    }
    static func sequence(_ body: Data) -> Data { node(0x30, body) }
    static func oid(_ bytes: [UInt8]) -> Data { node(6, Data(bytes)) }
    static func time(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        return node(0x18, Data(formatter.string(from: date).utf8))
    }
    static func read(_ bytes: [UInt8], _ offset: inout Int, tag: UInt8) throws -> Data {
        guard offset + 2 <= bytes.count, bytes[offset] == tag else { throw TVRemoteError.message("Clé RSA mal formée.") }
        offset += 1
        let first = bytes[offset]; offset += 1
        var length = Int(first)
        if first & 0x80 != 0 {
            let count = Int(first & 127)
            guard count > 0 && count <= 4 && offset + count <= bytes.count else { throw TVRemoteError.message("Taille RSA invalide.") }
            length = 0
            for _ in 0..<count { length = (length << 8) | Int(bytes[offset]); offset += 1 }
        }
        guard length <= bytes.count - offset else { throw TVRemoteError.message("Clé RSA tronquée.") }
        let value = Data(bytes[offset..<offset + length]); offset += length
        return value
    }
}
