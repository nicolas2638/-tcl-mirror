import WebKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import AVKit

@main
struct AirLecteurApp: App {
    @UIApplicationDelegateAdaptor(AirDelegate.self) var appDelegate
    @StateObject private var browser = Browser()
    @StateObject private var cinema = Lecteur()
    @StateObject private var tv = Tele()
    var body: some Scene {
        WindowGroup {
            Ecran()
                .environmentObject(browser)
                .environmentObject(cinema)
                .environmentObject(tv)
                .preferredColorScheme(.dark)
                .tint(.mintAir)
                .onAppear { cinema.browser = browser }
                #if targetEnvironment(simulator)
                .task {
                    if CommandLine.arguments.contains("--verify-local") {
                        await verifyLocal(browser, cinema)
                    }
                }
                #endif
        }
    }
}

extension Color {
    static let inkAir = Color(red:0.035,green:0.055,blue:0.095)
    static let cardAir = Color(red:0.083,green:0.112,blue:0.173)
    static let mintAir = Color(red:0.39,green:0.955,blue:0.806)
    static let lilacAir = Color(red:0.68,green:0.715,blue:1)
    static let softAir = Color(red:0.685,green:0.742,blue:0.828)
}
extension View {
    func surface(_ corner: CGFloat = 20) -> some View {
        self.background(Color.cardAir, in:RoundedRectangle(cornerRadius:corner))
            .overlay(RoundedRectangle(cornerRadius:corner).stroke(.white.opacity(0.085),lineWidth:1))
    }
}
struct FullAction: View {
    let title: String
    let icon: String
    var prominent = false
    var action: () -> Void
    var body: some View {
        Button(action:action) {
            Label(title, systemImage:icon)
                .font(.headline)
                .frame(maxWidth:.infinity, minHeight:52)
                .foregroundStyle(prominent ? Color.inkAir : Color.white)
                .background(prominent ? Color.mintAir : Color.cardAir,in:RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain)
    }
}
struct Key: View {
    let icon: String
    let title: String
    let tap: () -> Void
    init(_ icon: String, _ title: String, _ tap: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.tap = tap
    }
    var body: some View {
        Button(action:tap) {
            Image(systemName:icon).font(.system(size:18, weight:.medium))
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct Ecran: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    @State private var importFile = false
    @Environment(\.scenePhase) private var phase
    private let tick = Timer.publish(every:1.0, on:.main, in:.common).autoconnect()
    var body: some View {
        VStack(spacing:0) {
            if let tab = browser.current {
                BarAddress(tab:tab)
                WebPage(web:tab.web).id(tab.id)
                if let blocked = browser.blockedURL {
                    HStack {
                        Button("Ouvrir le lien · " + (blocked.host ?? "nouvel onglet")) {
                            browser.open(blocked,new:true)
                        }.lineLimit(1)
                        Spacer()
                        Key("xmark","Masquer") { browser.blockedURL = nil }
                    }.font(.subheadline).padding(.leading)
                }
            } else {
                Accueil { importFile = true }
            }
            if let text = browser.note {
                HStack {
                    Text(text).font(.subheadline).fixedSize(horizontal:false, vertical:true)
                    Spacer()
                    Key("xmark","Masquer") { browser.note = nil }
                }.padding(.leading).padding(.vertical,4).background(Color.orange.opacity(0.15))
            }
            if let f = cinema.film {
                Mini(name:f.name, status:cinema.error != nil ? "Lecture impossible" : cinema.external ? "AirPlay vidéo" : cinema.preparing ? "Chargement…" : cinema.playing ? "En lecture" : "En pause", playing:cinema.playing,
                     open:{ browser.panel = .player }, toggle:{ cinema.toggle() }, stop:{ cinema.stop() })
            }
            if let f = tv.current {
                Mini(name:f.name, status:tv.busy ? "Envoi à la TV…" : tv.device ?? "Reconnexion…",playing:tv.playing,
                     open:{ browser.panel = .remote }, toggle:{ tv.toggle() }, stop:{ tv.stop() })
            }
            if browser.current != nil { Barre() }
        }
        .background(Color.inkAir.ignoresSafeArea())
        .sheet(isPresented:Binding(get:{ browser.panel != nil },set:{ if !$0 { browser.panel = nil } })) {
            Panneau().presentationBackground(Color.inkAir)
                .interactiveDismissDisabled(cinema.pip)
                .presentationDragIndicator(.visible)
                .presentationDetents([.large])
        }
        .fileImporter(isPresented:$importFile, allowedContentTypes:[.movie,.mpeg4Movie,.quickTimeMovie]) { result in
            switch result {
            case .success(let url):
                cinema.start(Film(url:url,name:url.deletingPathExtension().lastPathComponent))
                browser.panel = .player
            case .failure:
                browser.note = "Impossible d’ouvrir ce fichier. Essaie une vidéo MP4 ou MOV."
            }
        }
        .onReceive(tick) { _ in
            if phase == .active && (browser.panel == .remote || tv.current != nil) { tv.update() }
        }
    }
}

struct Accueil: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    var files: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                HStack(spacing:9) {
                    Image(systemName:"airplayvideo").font(.title2.bold()).foregroundStyle(Color.mintAir)
                    Text("AirLecteur").font(.system(size:22, weight:.bold, design:.rounded))
                    Spacer()
                    if !browser.tabs.isEmpty { TabsKey() }
                    Key("questionmark.circle","Aide") { browser.panel = .help }
                }
                VStack(alignment:.leading,spacing:13) {
                    ZStack {
                        ForEach(0..<4) { i in
                            Ellipse().stroke(Color.mintAir.opacity(0.65 - Double(i)*0.14),lineWidth:1.4)
                                .frame(width:CGFloat(68+i*50),height:CGFloat(31+i*25))
                                .rotationEffect(.degrees(-18))
                        }
                        Image(systemName:"play.fill").font(.system(size:23,weight:.heavy))
                            .foregroundStyle(Color.inkAir).offset(x:2)
                            .frame(width:56,height:56).background(Color.mintAir,in:Circle())
                            .shadow(color:Color.mintAir.opacity(0.4),radius:20)
                    }.frame(maxWidth:.infinity,minHeight:155).accessibilityHidden(true)
                    Text("Sur grand écran").font(.system(size:30,weight:.bold,design:.rounded))
                    Text("Ouvre la page du film, lance la vidéo puis touche Diffuser.")
                        .font(.subheadline).foregroundStyle(Color.softAir).fixedSize(horizontal:false,vertical:true)
                    Button { browser.panel = .address } label: {
                        HStack(spacing:12) {
                            Image(systemName:"magnifyingglass")
                            Text("Site ou recherche").font(.headline)
                            Spacer()
                            Image(systemName:"arrow.right")
                        }.padding(.horizontal,16).frame(minHeight:54)
                            .background(Color.mintAir,in:RoundedRectangle(cornerRadius:17)).foregroundStyle(Color.inkAir)
                    }.buttonStyle(.plain).padding(.top,5)
                }
                .padding(20)
                .background(LinearGradient(colors:[Color(red:0.1,green:0.2,blue:0.3),Color(red:0.095,green:0.112,blue:0.205)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:28))
                .overlay(RoundedRectangle(cornerRadius:28).stroke(Color.white.opacity(0.1)))
                HStack(spacing:12) {
                    quick("link","Lien vidéo","MP4 ou HLS") { browser.panel = .local }
                    quick("folder","Fichiers","Sur l’iPhone",files)
                }
                Button {
                    if let demo = Bundle.main.url(forResource:"Signal",withExtension:"mp4") {
                        cinema.start(Film(url:demo,name:"Test hors ligne"))
                        browser.panel = .player
                    } else { browser.note = "Vidéo de test introuvable." }
                } label: {
                    HStack(spacing:13) {
                        Image(systemName:"play.circle.fill").font(.title).foregroundStyle(Color.mintAir)
                        VStack(alignment:.leading,spacing:4) {
                            Text("Tester AirPlay").font(.headline)
                            Text("Vidéo locale avec son · 30 s").font(.caption).foregroundStyle(Color.softAir)
                        }
                        Spacer()
                        Image(systemName:"chevron.right").foregroundStyle(Color.softAir)
                    }.padding(16).surface()
                }.buttonStyle(.plain)
                Label("Navigation privée · session temporaire",systemImage:"lock.fill")
                    .font(.footnote).foregroundStyle(Color.softAir).frame(maxWidth:.infinity)
                    .padding(.bottom)
            }.padding(.horizontal,20).padding(.top,8).frame(maxWidth:620)
        }.background(LinearGradient(colors:[Color.cardAir.opacity(0.55),Color.inkAir],startPoint:.top,endPoint:.bottom))
    }
    func quick(_ symbol: String,_ title: String,_ subtitle: String,_ action: @escaping () -> Void) -> some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:6) {
                Image(systemName:symbol).font(.title3).foregroundStyle(Color.lilacAir).padding(.bottom,5)
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(Color.softAir)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface()
        }.buttonStyle(.plain)
    }
}
struct BarAddress: View {
    let tab: Onglet
    @EnvironmentObject var browser: Browser
    var body: some View {
        VStack(spacing:3) {
            HStack(spacing:2) {
                Key("house","Accueil") { browser.select(nil) }
                Button { browser.panel = .address } label: {
                    HStack {
                        Image(systemName:tab.web.url?.scheme == "https" ? "lock.fill" : "globe").font(.footnote)
                        Text(tab.web.url?.host ?? tab.title).font(.subheadline.bold()).lineLimit(1)
                        Spacer()
                    }.foregroundStyle(Color.white).padding(.horizontal,13).frame(height:40).surface(14)
                }.buttonStyle(.plain)
                Key(tab.web.isLoading ? "xmark" : "arrow.clockwise",tab.web.isLoading ? "Arrêter":"Recharger") {
                    if tab.web.isLoading { tab.web.stopLoading() } else { tab.web.reload() }
                }
            }
            GeometryReader { geo in
                Color.mintAir.frame(width:geo.size.width * tab.web.estimatedProgress)
                    .opacity(tab.web.isLoading ? 1 : 0)
            }.frame(height:2)
        }.padding(.horizontal,5).padding(.top,3)
    }
}
struct TabsKey: View {
    @EnvironmentObject var browser: Browser
    var body: some View {
        Button { browser.panel = .tabs } label: {
            Text("\(browser.tabs.count)").font(.system(size:13,weight:.bold,design:.rounded))
                .frame(width:23,height:23).overlay(RoundedRectangle(cornerRadius:6).stroke(lineWidth:1.7))
                .frame(width:44,height:44)
        }.buttonStyle(.plain).accessibilityLabel("Onglets, \(browser.tabs.count) ouverts")
    }
}
struct Barre: View {
    @EnvironmentObject var browser: Browser
    var body: some View {
        HStack(spacing:1) {
            Key("chevron.backward","Précédent") { browser.current?.web.goBack() }
                .disabled(browser.current?.web.canGoBack != true)
            Key("chevron.forward","Suivant") { browser.current?.web.goForward() }
                .disabled(browser.current?.web.canGoForward != true)
            Spacer(minLength:0)
            Button {
                browser.current?.refresh()
                browser.panel = .videos
            } label: {
                HStack(spacing:6) {
                    Image(systemName:"airplayvideo")
                    Text("Diffuser").font(.subheadline.bold())
                    if !browser.films.isEmpty {
                        Text("\(browser.films.count)").font(.caption.bold()).padding(.horizontal,5).padding(.vertical,2)
                            .background(Color.black.opacity(0.14),in:Capsule())
                    }
                }.padding(.horizontal,13).frame(minHeight:44).lineLimit(1).minimumScaleFactor(0.8)
                    .background(Color.mintAir,in:Capsule()).foregroundStyle(Color.inkAir)
            }.buttonStyle(.plain)
            Spacer(minLength:0)
            Key("plus","Nouvel onglet") { browser.select(nil); browser.panel = .address }
            TabsKey()
        }.padding(.horizontal,9).padding(.top,8).padding(.bottom,3)
    }
}
struct Mini: View {
    let name: String
    let status: String
    let playing: Bool
    var open: () -> Void
    var toggle: () -> Void
    var stop: () -> Void
    var body: some View {
        HStack(spacing:4) {
            Button(action: open) {
                HStack(spacing:11) {
                    Image(systemName:"play.rectangle.fill").foregroundStyle(Color.mintAir).font(.title2)
                    VStack(alignment:.leading,spacing:3) {
                        Text(name).font(.subheadline.bold()).lineLimit(1)
                        Text(status).font(.caption).foregroundStyle(Color.softAir).lineLimit(1)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Key(playing ? "pause.fill":"play.fill",playing ? "Pause":"Lecture",toggle)
            Key("xmark","Arrêter",stop)
        }.padding(.leading,16).padding(.trailing,6).padding(.vertical,6).background(Color.cardAir)
    }
}

#if targetEnvironment(simulator)
@MainActor
private func verifyLocal(_ browser: Browser, _ cinema: Lecteur) async {
    let output = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("smoke.txt")
    func log(_ text:String) { try? text.write(to:output,atomically:true,encoding:.utf8) }
    func waitFor(_ test: () -> Bool) async -> Bool {
        for _ in 0..<90 {
            if test() { return true }
            try? await Task.sleep(nanoseconds:200_000_000)
        }
        return false
    }
    log("START")
    guard let demo = Bundle.main.url(forResource:"Signal",withExtension:"mp4") else { log("FAIL resource"); return }
    cinema.start(Film(url:demo,name:"Test"))
    browser.panel = .player
    guard await waitFor({ cinema.player.currentTime().seconds > 0.6 }) else {
        log("FAIL local video " + (cinema.error ?? "timeout"))
        return
    }
    browser.panel = nil
    let pos = cinema.player.currentTime().seconds
    guard await waitFor({ cinema.player.currentTime().seconds > pos + 1.5 }) else { log("FAIL mini player"); return }
    cinema.stop()
    log("LOCAL OK")
    guard let first = browser.fixturePage() else { log("FAIL first tab"); return }
    first.web.loadHTMLString("<html><body>Test</body></html>",baseURL:nil)
    guard await waitFor({ first.web.url != nil && !first.web.isLoading }) else { log("FAIL first page"); return }
    browser.allowNextWindow()
    _ = try? await first.web.evaluateJavaScript("window.open('about:blank','_blank'); true")
    guard await waitFor({browser.tabs.count == 2 && browser.current?.web.isLoading == false}),
          let second = browser.current, second !== first else { log("FAIL window.open"); return }
    log("TABS OK")
    second.web.loadHTMLString("""
        <html><body><iframe srcdoc="<video preload='none' src='https://example.invalid/video.mp4'></video>"></iframe></body></html>
        """,baseURL:nil)
    guard await waitFor({ browser.films.first?.url?.host == "example.invalid" }) else { log("FAIL frame"); return }
    browser.close(second)
    guard browser.current === first && browser.films.isEmpty else { log("FAIL close"); return }
    browser.erase()
    log("PASS local AVPlayer, minimized playback, window.open, iframe, close")
}
#endif
