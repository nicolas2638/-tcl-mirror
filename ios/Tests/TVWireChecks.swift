import Foundation

// Host-side protocol checks; run before the iOS build (no TV or credentials needed).
@main struct TVWireChecks {
    static func main() throws {
        func check(_ condition: Bool, _ label: String) throws {
            if !condition { throw TVRemoteError.message("FAILED: " + label) }
        }
        func rejects(_ label: String, _ operation: () throws -> Void) throws {
            var rejected = false
            do { try operation() } catch { rejected = true }
            try check(rejected, label)
        }
        // Independent, literal wire vectors derived from the Android TV protobuf schema.
        let home = TVWire.data(10, TVWire.int(1, 3) + TVWire.int(2, 3))
        try check(home == Data([0x52, 4, 8, 3, 0x10, 3]), "HOME short press")
        let outer = try TVWire.fields(home)
        let key = try TVWire.fields(outer[0].bytes)
        try check(outer[0].number == 10 && key[0].integer == 3 && key[1].integer == 3, "key decode")
        try check(TVWire.pairing(31, Data()) == Data([8,2,16,0xc8,1,0xfa,1,0]), "pairing envelope")
        try check(TVWire.data(9, TVWire.int(1, 150)) == Data([0x4a,3,8,0x96,1]), "ping response")
        for value in [UInt64(0),1,127,128,16384,UInt64.max] {
            var offset = 0
            let encoded = TVWire.varint(value)
            let decoded = try TVWire.readVarint(Array(encoded), &offset)
            try check(decoded == value && offset == encoded.count, "varint boundary")
        }
        // Every possible two-chunk split, including the middle of a multi-byte length.
        let long = TVWire.string(1, String(repeating: "a", count: 300))
        let stream = TVWire.varint(UInt64(long.count)) + long + TVWire.varint(UInt64(home.count)) + home
        for split in 0...stream.count {
            var framer = TVWire.Framer()
            var messages = try framer.append(Data(stream.prefix(split)))
            messages += try framer.append(Data(stream.dropFirst(split)))
            try check(messages == [long, home], "fragmented/coalesced frame at \(split)")
        }
        var byteFramer = TVWire.Framer(); var messages: [Data] = []
        for byte in stream { messages += try byteFramer.append(Data([byte])) }
        try check(messages == [long, home], "byte-by-byte delivery")
        var offset = 0
        let incomplete = try TVWire.readVarint([0x80], &offset)
        try check(incomplete == nil && offset == 0, "partial varint does not consume")
        try rejects("varint overflow") { var index = 0; _ = try TVWire.readVarint(Array(repeating: 0xff, count: 10), &index) }
        try rejects("zero field number") { _ = try TVWire.fields(Data([0,0])) }
        try rejects("truncated field") { _ = try TVWire.fields(Data([0x0a,4,1])) }
        try rejects("unsupported wire type") { _ = try TVWire.fields(Data([0x0b])) }
        try rejects("truncated fixed64") { _ = try TVWire.fields(Data([9,1,2])) }
        try rejects("oversized frame") { var f = TVWire.Framer(); _ = try f.append(TVWire.varint(65537)) }
        try rejects("empty frame") { var f = TVWire.Framer(); _ = try f.append(Data([0])) }
        let unknown = Data([0x15,1,2,3,4]) + TVWire.int(3, 42)
        let decoded = try TVWire.fields(unknown)
        try check(decoded.count == 1 && decoded[0].integer == 42, "skip unknown fixed32")
        print("TVWire checks passed: vectors, boundaries, all stream splits and malformed input.")
    }
}
