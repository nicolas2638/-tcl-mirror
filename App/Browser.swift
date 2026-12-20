import SwiftUI
import WebKit

@MainActor
final class Onglet: Identifiable {
    let id = UUID()
    let web: WKWebView
    var media: [String:[Film]] = [:]
    var frames: [String:WKFrameInfo] = [:]
    var loading: NSKeyValueObservation?
    var progress: NSKeyValueObservation?
    var title: String { web.title?.isEmpty == false ? web.title! : (web.url?.host ?? "Nouvel onglet") }
    init(web: WKWebView) { self.web = web }

    func clear() {
        media.removeAll()
        frames.removeAll()
    }
    func refresh() {
        let js = "globalThis.airLecteurWatch?.scan(); true"
        web.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
        for f in frames.values where !f.isMainFrame {
            web.evaluateJavaScript(js, in: f, in: .defaultClient) { _ in }
        }
    }
    var films: [Film] { media.values.flatMap { $0 }.sorted(by: Film.rank) }
}

@MainActor
final class Bridge: NSObject, WKScriptMessageHandler {
    weak var owner: Browser?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

@MainActor
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var tabs = [Onglet]()
    @Published private(set) var selected: UUID?
    @Published var note: String?
    @Published var blockedURL: URL?
    @Published var panel: Panel?
    @Published var protectPlayback = false
    private var data = WKWebsiteDataStore.nonPersistent()
    private let bridge = Bridge()
    private let limit = 12
    private var lastPopup = Date.distantPast
    private var temporaryPermission: UUID?
    private weak var enabledTab: Onglet?
    func allowNextWindow() {
        guard let tab = current else { return }
        clearPermission()
        let key = UUID()
        temporaryPermission = key
        enabledTab = tab
        tab.web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        note = "Une fenêtre automatique autorisée pendant 30 s. Relance le film."
        DispatchQueue.main.asyncAfter(deadline:.now()+30) { [weak self] in
            guard let self, self.temporaryPermission == key else { return }
            self.clearPermission()
        }
    }
    private func clearPermission() {
        enabledTab?.web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        temporaryPermission = nil
        enabledTab = nil
        if note?.hasPrefix("Une fenêtre automatique") == true { note = nil }
    }
    private lazy var observerCode: String = {
        guard let file = Bundle.main.url(forResource: "Media", withExtension: "js"),
              let source = try? String(contentsOf: file, encoding: .utf8) else { return "" }
        return source
    }()
    enum Panel: String, Identifiable {
        case tabs, videos, help, local, address, player, remote
        var id: String { rawValue }
    }
    var current: Onglet? { tabs.first { $0.id == selected } }
    var films: [Film] { current?.films ?? [] }
    override init() {
        super.init()
        bridge.owner = self
    }
    func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = data
        c.allowsInlineMediaPlayback = true
        c.allowsAirPlayForMediaPlayback = true
        c.allowsPictureInPictureMediaPlayback = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        let ctl = WKUserContentController()
        ctl.add(bridge, contentWorld: .defaultClient, name: "airMedia")
        let user = WKUserScript(source: observerCode, injectionTime: .atDocumentEnd,
                                forMainFrameOnly: false, in: .defaultClient)
        ctl.addUserScript(user)
        c.userContentController = ctl
        return c
    }
    private func create(_ config: WKWebViewConfiguration) -> Onglet? {
        guard tabs.count < limit else { note = "12 onglets ouverts. Ferme un onglet pour continuer."; return nil }
        let web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.keyboardDismissMode = .onDrag
        web.underPageBackgroundColor = UIColor(red:0.038,green:0.064,blue:0.11,alpha:1)
        let tab = Onglet(web: web)
        tab.loading = web.observe(\.isLoading, options: [.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
        tab.progress = web.observe(\.estimatedProgress, options: [.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
        tabs.append(tab)
        select(tab)
        if protectPlayback { web.setAllMediaPlaybackSuspended(true, completionHandler: nil) }
        return tab
    }
    func open(_ url: URL, new: Bool) {
        guard Film.network(url.absoluteString) != nil else { note = "Adresse web non valide."; return }
        guard let t = (new || current == nil) ? create(configuration()) : current else { return }
        t.web.load(URLRequest(url: url))
    }
    func select(_ t: Onglet?) {
        if current?.id != t?.id {
            clearPermission()
            current?.web.pauseAllMediaPlayback(completionHandler: nil)
        }
        selected = t?.id
        blockedURL = nil
    }
    func close(_ tab: Onglet) {
        if enabledTab === tab { clearPermission() }
        let was = selected == tab.id
        tab.web.pauseAllMediaPlayback(completionHandler: nil)
        tab.web.stopLoading()
        tab.web.uiDelegate = nil
        tab.web.navigationDelegate = nil
        tab.clear()
        tabs.removeAll { $0.id == tab.id }
        if was { select(tabs.last) }
    }
    func erase() {
        for t in tabs { close(t) }
        data = .nonPersistent()
        blockedURL = nil
    }
    func suspend(_ flag: Bool) {
        guard flag != protectPlayback else { return }
        protectPlayback = flag
        for t in tabs {
            if flag { t.web.pauseAllMediaPlayback(completionHandler: nil) }
            t.web.setAllMediaPlaybackSuspended(flag, completionHandler: nil)
        }
    }
    func receive(_ m: WKScriptMessage) {
        guard let t = tabs.first(where: { $0.web === m.webView }),
              let body = m.body as? [String:Any], let frame = body["frame"] as? String,
              frame.count <= 40, let items = body["items"] as? [[String:Any]] else { return }
        guard t.media[frame] != nil || t.media.count < 64 else { return }
        let films = items.prefix(40).compactMap { Film(item: $0, title: t.title) }
        if films.isEmpty { t.media[frame] = nil; t.frames[frame] = nil }
        else { t.frames[frame] = m.frameInfo; t.media[frame] = films }
        if t.id == selected { objectWillChange.send() }
    }
    func showWebPicker(_ film: Film) {
        guard let tab = current, let f = tab.media.first(where: { $0.value.contains { $0.id == film.id } }),
              let info = tab.frames[f.key], !film.restricted else {
            note = "Relance la vidéo sur la page, puis réessaie."
            return
        }
        tab.web.callAsyncJavaScript("return globalThis.airLecteurWatch?.direct(videoID) || false;",
              arguments: ["videoID":film.id], in: info, in: .defaultClient) { [weak self] result in
            guard case .success(let value) = result, value as? Bool == true else {
                self?.note = "Lecteur inaccessible. Essaie les commandes AirPlay du site."
                return
            }
        }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let parent = tabs.first(where: { $0.web === webView }), parent.id == selected else { return nil }
        guard Date().timeIntervalSince(lastPopup) > 0.6 else {
            if let u = navigationAction.request.url, let accepted = Film.network(u.absoluteString) { blockedURL = accepted }
            return nil
        }
        lastPopup = Date()
        clearPermission()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Conserver la configuration fournie par WebKit pour les pages ouvertes par window.open.
        return create(configuration)?.web
    }
    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.web === webView }) { close(tab) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        if ["http","https","blob","about","data",""].contains(scheme) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { note = "Ce lien demande une autre application." }
        }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tabs.first(where: { $0.web === webView })?.clear()
        objectWillChange.send()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let t = tabs.first(where: { $0.web === webView })
        t?.refresh()
        objectWillChange.send()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let n = error as NSError
        if n.code != NSURLErrorCancelled && n.code != 102 && webView === current?.web {
            note = "Page indisponible. Vérifie l’adresse et la connexion Internet."
        }
        objectWillChange.send()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        tabs.first(where: { $0.web === webView })?.clear()
        if webView === current?.web { note = "La page a été suspendue par iOS. Touche Recharger pour la rouvrir." }
    }
    private func popup(_ web: WKWebView, message: String, frame: WKFrameInfo, asks: Bool, then: @escaping (Bool) -> Void) {
        guard web === current?.web, let vc = web.window?.rootViewController,
              vc.presentedViewController == nil else { then(false); return }
        let host = frame.request.url?.host ?? "Page web"
        let alert = UIAlertController(title: host, message: String(message.prefix(400)), preferredStyle: .alert)
        if asks { alert.addAction(UIAlertAction(title:"Annuler", style:.cancel) { _ in then(false) }) }
        alert.addAction(UIAlertAction(title:"OK", style:.default) { _ in then(true) })
        vc.present(alert, animated:true)
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        popup(webView, message:message, frame:frame, asks:false) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        popup(webView, message:message, frame:frame, asks:true, then:completionHandler)
    }
}

struct WebPage: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

#if targetEnvironment(simulator)
extension Browser {
    func fixturePage() -> Onglet? { create(configuration()) }
}
#endif
