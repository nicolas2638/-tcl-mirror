import Foundation
import CryptoKit

@main
struct Checks {
    static func main() {
        let start = URL(string: "capturenico://demander")!
        precondition(CaptureRules.accepts(start))
        for s in ["https://demander", "capturenico://demander?record=1", "capturenico://other", "capturenico://demander/path"] {
            precondition(!CaptureRules.accepts(URL(string: s)!))
        }
        precondition(CaptureRules.acceptsFile(Data("CAPTURE-NICO/1 REQUEST\n".utf8)))
        precondition(!CaptureRules.acceptsFile(Data("CAPTURE-NICO/1 START\n".utf8)))
        let full = CaptureRules.dimensions(width: 402, height: 874, scale: 3, compact: false)!
        precondition(full.0 == 1206 && full.1 == 2622)
        let small = CaptureRules.dimensions(width: 874, height: 402, scale: 3, compact: true)!
        precondition(small.0 == 1600 && small.1 == 734)
        precondition(CaptureRules.dimensions(width: .nan, height: 874, scale: 2, compact: false) == nil)
        precondition(CaptureRules.dimensions(width: 1, height: 14, scale: 3, compact: true) == nil)
        precondition(CaptureRules.clock(91.4) == "01:31")
        precondition(CaptureRules.clock(3661) == "1:01:01")
        let fixture = "CN1|1800000000|9999aaaa1111bbbb2222cccc3333dddd|f4411adf808d718bd52d56cad520287a10b0e3dacb74421c8bf25ed5acbe5b7c"
        let key = "0123456789ABCDEF0123456789ABCDEF"
        let time: Int64 = 1800000000
        var gate = RequestGate()
        let bytes = Data(fixture.utf8)
        precondition(!gate.accept(bytes, key: key, now: time - 46))
        precondition(!gate.accept(bytes, key: key, now: time + 46))
        precondition(!gate.accept(bytes, key: RequestGate.freshKey(), now: time))
        for wrong in ["", String(repeating: "a", count: 160), "CN1", fixture + "|upload",
                      fixture.replacingOccurrences(of: "9999", with: "0000"),
                      fixture.replacingOccurrences(of: "CN1|", with: "CN2|")] {
            precondition(!gate.accept(Data(wrong.utf8), key: key, now: time))
        }
        precondition(gate.accept(bytes, key: key, now: time))
        precondition(!gate.accept(bytes, key: key, now: time + 1))
        print("OK • entrées, dimensions, minuteur, authentification, expiration et doublons")
    }
}
