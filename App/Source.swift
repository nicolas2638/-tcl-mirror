import Foundation

struct Film: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL?
    let type: String
    var time: Double
    let playing: Bool
    let area: Int
    let restricted: Bool
    var local: Bool { url?.isFileURL == true }
    var transferable: Bool { !restricted && url != nil }
    var kind: String {
        if restricted { return "Lecteur du site uniquement" }
        guard url != nil else { return "Flux intégré" }
        if local { return "Fichier de l’iPhone" }
        if type.lowercased().contains("mpegurl") { return "HLS" }
        if type == "video/mp4" { return "MP4" }
        return "Vidéo web"
    }
    var detail: String {
        if let host = url?.host { return "\(kind)  ·  \(host)" }
        return kind
    }
    static func network(_ text: String) -> URL? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.utf8.count <= 32768,
              !raw.contains("\n"), !raw.contains("\r"),
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func address(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let u = network(s) { return u }
        guard !s.contains("://"), !s.hasPrefix("javascript:"), !s.hasPrefix("data:"),
              !s.hasPrefix("file:"), !s.hasPrefix("blob:") else { return nil }
        if !s.contains(" "), s.prefix(while: { $0 != "/" }).contains(".") {
            return network("https://" + s)
        }
        var c = URLComponents(string: "https://duckduckgo.com/")
        c?.queryItems = [URLQueryItem(name: "q", value: s)]
        return c?.url
    }
    static func mime(_ url: URL?, supplied: String = "") -> String {
        let ext = url?.pathExtension.lowercased()
        if ext == "m3u8" || supplied.lowercased().contains("mpegurl") {
            return "application/x-mpegURL"
        }
        if ext == "mov" { return "video/quicktime" }
        if ext == "webm" { return "video/webm" }
        return "video/mp4"
    }
    init(url: URL, name: String) {
        id = UUID().uuidString
        self.url = url
        self.name = name
        type = Self.mime(url)
        time = 0
        playing = false
        area = 0
        restricted = false
    }
    init?(item: [String:Any], title: String) {
        guard let key = item["key"] as? String, !key.isEmpty, key.count < 90 else { return nil }
        id = key
        restricted = item["restricted"] as? Bool ?? false
        let u = Self.network(item["url"] as? String ?? "")
        url = restricted ? nil : u
        type = Self.mime(u, supplied: item["mime"] as? String ?? "")
        let t = (item["pos"] as? NSNumber)?.doubleValue ?? 0
        time = t.isFinite && t >= 0 && t < 604800 ? t : 0
        playing = item["playing"] as? Bool ?? false
        area = min(100000000, max(0, (item["area"] as? NSNumber)?.intValue ?? 0))
        let label = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = label.isEmpty ? title : label
        name = chosen.isEmpty ? "Vidéo de la page" : String(chosen.prefix(100))
    }
    static func rank(_ a: Film, _ b: Film) -> Bool {
        if a.playing != b.playing { return a.playing }
        if a.area != b.area { return a.area > b.area }
        if a.transferable != b.transferable { return a.transferable }
        return a.id < b.id
    }
}
