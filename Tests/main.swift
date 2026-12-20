import Foundation
for u in ["javascript:void(0)", "data:text/html,test","file:///etc/hosts","blob:https://example.com/abc","https://a:b@example.com/a","https://example.com/a\nb",""] {
    precondition(Film.network(u) == nil)
}
precondition(Film.address("test.example/film")?.scheme == "https")
precondition(Film.address("chercher un film")?.host == "duckduckgo.com")
precondition(Film.address("javascript:alert(1)") == nil)
precondition(Film(item:[:],title:"") == nil)
let item = Film(item:["key":"a","url":"https://example.com/video.M3U8?q=2","pos":31.0,"playing":true],title:"Film")!
precondition(item.transferable && item.kind == "HLS" && item.time == 31 && item.playing)
let denied = Film(item:["key":"b","url":"https://example.com/f.mp4","restricted":true,"pos":-10],title:"Film")!
precondition(!denied.transferable && denied.url == nil && denied.time == 0)
let opaque = Film(item:["key":"c","url":"blob:https://example.com/f","area":16],title:"")!
precondition(!opaque.transferable && !opaque.restricted)
precondition([denied,opaque,item].sorted(by:Film.rank).first == item)
let local = Film(url:URL(fileURLWithPath:"App/Signal.mp4"),name:"Test")
precondition(local.local && local.transferable && local.type == "video/mp4")
print("OK · adresses, formats, position, sources protégées, classement et fichier local")
