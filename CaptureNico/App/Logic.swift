import Foundation
import CryptoKit

/// Only a request can enter from a URL or the network. The user decides in iOS.
enum CaptureRules {
    static let requestURL = "capturenico://demander"
    static let port: UInt16 = 49383
    static let waitSeconds: TimeInterval = 120
    static let maxSkew: Int64 = 45
    static let limits = [0, 30, 60, 300, 900, 1800]

    static func accepts(_ url: URL) -> Bool {
        url.absoluteString == requestURL || url.absoluteString == requestURL + "/"
    }
    static func acceptsFile(_ bytes: Data) -> Bool {
        bytes == Data("CAPTURE-NICO/1 REQUEST\n".utf8)
    }
    static func dimensions(width: Double, height: Double, scale: Double, compact: Bool) -> (Int, Int)? {
        let w = width * scale, h = height * scale
        guard width > 0, height > 0, scale > 0, w.isFinite, h.isFinite,
              w >= 16, h >= 16, w <= 32_768, h <= 32_768 else { return nil }
        let ratio = min(1, (compact ? 1600.0 : 3840.0) / max(w, h))
        let pw = Int(w * ratio) / 2 * 2
        let ph = Int(h * ratio) / 2 * 2
        return pw >= 16 && ph >= 16 ? (pw, ph) : nil
    }
    static func duration(_ seconds: Int) -> String {
        if seconds == 0 { return "Sans limite" }
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }
    static func clock(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s/3600, s/60%60, s%60)
                         : String(format: "%02d:%02d", s/60, s%60)
    }
}

/// One local-network message type only. No path, URL, shell text, upload or recording controls.
struct RequestGate {
    private var seen = [String: Int64]()
    static func freshKey() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
    }
    static func hex(_ s: Substring, count: Int) -> Bool {
        s.utf8.count == count && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    mutating func accept(_ message: Data, key: String, now: Int64) -> Bool {
        guard message.count <= 140, key.utf8.count == 32, now > 0,
              let text = String(data: message, encoding: .ascii) else { return false }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "CN1", parts[1].count == 10,
              let stamp = Int64(parts[1]), stamp > 0, abs(stamp - now) <= CaptureRules.maxSkew,
              Self.hex(parts[2], count: 32), Self.hex(parts[3], count: 64) else { return false }
        let nonce = String(parts[2])
        seen = seen.filter { $0.value >= now - CaptureRules.maxSkew }
        guard seen[nonce] == nil, seen.count < 64 else { return false }
        let raw = Data(parts.prefix(3).joined(separator: "|").utf8)
        var mac = Data()
        var suffix = parts[3]
        while !suffix.isEmpty {
            guard let byte = UInt8(suffix.prefix(2), radix: 16) else { return false }
            mac.append(byte)
            suffix = suffix.dropFirst(2)
        }
        let secret = SymmetricKey(data: Data(key.utf8))
        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: raw, using: secret) else { return false }
        seen[nonce] = stamp
        return true
    }
}
