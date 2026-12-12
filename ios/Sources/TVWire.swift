import Foundation

enum TVRemoteError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

// Minimal protobuf wire codec for Android TV Remote v2. No generated runtime needed.
// Wire reference: tronikos/androidtvremote2, polo.proto and remotemessage.proto.
enum TVWire {
    struct Field {
        let number: Int
        var integer: UInt64 = 0
        var bytes = Data()
    }
    static func varint(_ value: UInt64) -> Data {
        var value = value, out = Data()
        repeat {
            let byte = UInt8(value & 127); value >>= 7
            out.append(byte | (value > 0 ? 128 : 0))
        } while value > 0
        return out
    }
    static func int(_ number: Int, _ value: UInt64) -> Data {
        varint(UInt64(number << 3)) + varint(value)
    }
    static func data(_ number: Int, _ value: Data) -> Data {
        varint(UInt64((number << 3) | 2)) + varint(UInt64(value.count)) + value
    }
    static func string(_ number: Int, _ value: String) -> Data { data(number, Data(value.utf8)) }
    static func readVarint(_ bytes: [UInt8], _ offset: inout Int) throws -> UInt64? {
        let start = offset
        var value: UInt64 = 0
        for index in 0..<10 {
            guard offset < bytes.count else { offset = start; return nil }
            let byte = bytes[offset]; offset += 1
            if index == 9 && byte > 1 { throw TVRemoteError.message("Entier réseau invalide.") }
            value |= UInt64(byte & 127) << (index * 7)
            if byte & 128 == 0 { return value }
        }
        throw TVRemoteError.message("Entier réseau trop long.")
    }
    static func fields(_ data: Data) throws -> [Field] {
        let bytes = Array(data); var offset = 0; var result: [Field] = []
        while offset < bytes.count {
            guard let tag = try readVarint(bytes, &offset), tag >> 3 > 0,
                  tag >> 3 <= 536870911 else { throw TVRemoteError.message("Message TV invalide.") }
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let value = try readVarint(bytes, &offset) else { throw TVRemoteError.message("Message TV tronqué.") }
                result.append(Field(number: number, integer: value))
            case 2:
                guard let length = try readVarint(bytes, &offset), length <= UInt64(bytes.count - offset) else {
                    throw TVRemoteError.message("Taille de message TV invalide.")
                }
                result.append(Field(number: number, bytes: Data(bytes[offset..<offset + Int(length)])))
                offset += Int(length)
            case 1, 5:
                let size = tag & 7 == 1 ? 8 : 4
                guard bytes.count - offset >= size else { throw TVRemoteError.message("Message TV tronqué.") }
                offset += size
            default: throw TVRemoteError.message("Format réseau TV non pris en charge.")
            }
        }
        return result
    }
    static func pairing(_ field: Int, _ payload: Data) -> Data {
        int(1, 2) + int(2, 200) + data(field, payload)
    }
    struct Framer {
        private var buffer = Data()
        mutating func append(_ chunk: Data) throws -> [Data] {
            // A TV message is capped at 64 KiB; receive chunks are at most 16 KiB.
            guard buffer.count + chunk.count <= 81920 else { throw TVRemoteError.message("Message TV trop grand.") }
            buffer.append(chunk)
            var messages: [Data] = []
            while !buffer.isEmpty {
                var offset = 0
                guard let size = try TVWire.readVarint(Array(buffer), &offset) else { break }
                guard size > 0 && size <= 65536 else { throw TVRemoteError.message("Taille de trame TV invalide.") }
                guard buffer.count - offset >= Int(size) else { break }
                messages.append(Data(buffer.dropFirst(offset).prefix(Int(size))))
                buffer = Data(buffer.dropFirst(offset + Int(size)))
            }
            return messages
        }
    }
}
