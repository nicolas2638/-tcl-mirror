import SwiftUI

struct TCLRootView: View {
    @StateObject private var capture = CaptureController()
    @StateObject private var remote = AndroidTVRemote()
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TabView {
            MirrorView(capture: capture).tabItem { Label("Recopie", systemImage: "rectangle.on.rectangle") }
            TVRemoteView(remote: remote, mirroring: capture.busy)
                .tabItem { Label("Télécommande", systemImage: "appletvremote.gen4") }
        }
        .tint(.green)
        .onChange(of: scenePhase) { _, phase in
            // Only stop the remote socket; CaptureController owns its independent stream.
            if phase == .background { capture.setBackground(true);remote.disconnect() }
            else if phase == .active { capture.setBackground(false) }
        }
    }
}

struct TVRemoteView: View {
    @ObservedObject var remote: AndroidTVRemote
    let mirroring: Bool
    @StateObject private var discovery = TVRemoteDiscovery()
    @AppStorage("androidTVRemoteHost") private var host = ""
    @State private var code = ""
    @State private var confirmForget = false
    @State private var confirmPower = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        NavigationStack {
            Form {
                Section("Télévision Android TV") {
                    Text(discovery.status).font(.footnote).foregroundStyle(.secondary)
                    ForEach(discovery.televisions) { tv in
                        Button(tv.name) { host = tv.host; code = "" }
                    }
                    TextField("Adresse IP ou nom réseau de la TV", text: $host)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    HStack {
                        Button("Connecter") { remote.connect(host: host, pair: false) }
                        Spacer()
                        Button("Rechercher") { discovery.search() }
                    }
                    Button("Associer avec un code TV") { code = ""; remote.connect(host: host, pair: true) }
                    Text("Première utilisation : allume la TV et associe-la. Le code Android TV est différent du code de recopie TCL Mirror.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.disabled(remote.busy || remote.ready)

                if remote.needsCode {
                    Section("Code affiché sur la télévision") {
                        TextField("6 caractères, par exemple A1B2C3", text: $code)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .onSubmit { remote.submit(code: code) }
                        Button("Valider le code") { remote.submit(code: code) }
                    }
                }
                Section {
                    Text(remote.status).font(.callout).accessibilityLabel("État : " + remote.status)
                    if !remote.televisionModel.isEmpty { Text(remote.televisionModel).font(.footnote).foregroundStyle(.secondary) }
                    if remote.busy || remote.ready { Button("Déconnecter la télécommande") { remote.disconnect(); code = "" } }
                }
                Section("Navigation") {
                    VStack(spacing: 12) {
                        key("Haut", "chevron.up", 19)
                        HStack(spacing: 12) {
                            key("Gauche", "chevron.left", 21)
                            key("OK", "checkmark", 23)
                            key("Droite", "chevron.right", 22)
                        }
                        key("Bas", "chevron.down", 20)
                        HStack(spacing: 12) {
                            key("Retour", "arrow.uturn.backward", 4)
                            key("Accueil", "house", 3)
                            key("Menu", "line.3.horizontal", 82)
                        }
                    }.padding(.vertical, 8)
                }.disabled(!remote.ready)
                Section("Son et lecture") {
                    LazyVGrid(columns: columns, spacing: 12) {
                        key("Volume −", "speaker.minus", 25)
                        key("Muet", "speaker.slash", 164)
                        key("Volume +", "speaker.plus", 24)
                        key("Reculer", "backward", 89)
                        key("Lecture / pause", "playpause", 85)
                        key("Avancer", "forward", 90)
                    }.padding(.vertical, 8)
                }.disabled(!remote.ready)
                Section("Télévision") {
                    LazyVGrid(columns: columns, spacing: 12) {
                        key("Chaîne −", "minus", 167)
                        key("Source", "rectangle.on.rectangle") { remote.showSources() }
                            .contextMenu { Button("Touche Source Android") { remote.pressCompatibility(178) } }
                        key("Chaîne +", "plus", 166)
                        key("Guide", "list.bullet.rectangle") { remote.pressCompatibility(172) }
                        key("Infos", "info.circle") { remote.showProgrammeInfo() }
                        key("Réglages", "gearshape") { remote.pressCompatibility(176) }
                    }.padding(.vertical, 8)
                    DisclosureGroup("Pavé numérique") {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach([1,2,3,4,5,6,7,8,9,0], id: \.self) { digit in
                                Button(String(digit)) { remote.press(UInt64(7 + digit)) }
                                    .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.bordered)
                            }
                        }.padding(.vertical, 8)
                    }
                    Button("Mettre la TV en veille", role: .destructive) { confirmPower = true }
                    Button("Réveiller la TV connectée") { remote.wakeTelevision() }
                    Button("Informations de la TV et de TCL Mirror") { remote.showTVInformation() }
                    Text("Infos affiche les informations du programme lorsque l’application TV les propose. Source ouvre les entrées disponibles avec la nouvelle application TCL Mirror pour TV.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.disabled(!remote.ready)
                Section("À savoir") {
                    Text("La télécommande utilise Android TV Remote Service v2. Si aucune TV n’apparaît, saisis son IP et vérifie que ce service système est à jour sur la TV.")
                    Text("Réveil : uniquement si la TV conserve sa connexion réseau en veille. Source, chaînes et guide dépendent du modèle et de l’application ouverte.")
                    if mirroring {
                        Text("Recopie en cours : changer d’onglet garde le flux actif. Accueil, Retour ou Source sur la TV peuvent quitter le récepteur et interrompre l’affichage.")
                    }
                    Button("Oublier l’association locale", role: .destructive) { confirmForget = true }
                        .disabled(host.isEmpty || remote.busy)
                }.font(.footnote)
            }
            .navigationTitle("Télécommande")
            .confirmationDialog("Mettre la TV en veille ? La recopie sera interrompue sur la TV.", isPresented: $confirmPower, titleVisibility: .visible) {
                Button("Mettre en veille", role: .destructive) { remote.sleepTelevision() }
            }
            .confirmationDialog("Oublier cette association sur l’iPhone ?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Oublier", role: .destructive) { remote.forget(host: host); code = "" }
            }
        }
    }
    private func key(_ title: String, _ symbol: String, _ code: UInt64) -> some View {
        key(title, symbol) { remote.press(code) }
    }
    private func key(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) { Image(systemName: symbol).font(.title3); Text(title).font(.caption) }
                .frame(maxWidth: .infinity, minHeight: 54)
        }.buttonStyle(.bordered).accessibilityLabel(title)
    }
}

final class TVRemoteDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct TV: Identifiable { let id: String; let name: String; let host: String }
    @Published private(set) var televisions: [TV] = []
    @Published private(set) var status = "Recherche des télévisions Android TV…"
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var deadline: DispatchWorkItem?
    override init() { super.init(); search() }
    func search() {
        browser?.stop(); services.forEach { $0.stop(); $0.delegate = nil }; services = []; televisions = []
        deadline?.cancel(); status = "Recherche des télévisions Android TV…"
        let browser = NetServiceBrowser(); self.browser = browser; browser.delegate = self
        browser.searchForServices(ofType: "_androidtvremote2._tcp.", inDomain: "local.")
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.televisions.isEmpty else { return }
            self.status = "Aucune TV détectée. Tu peux saisir son adresse IP."
        }
        deadline = work; DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        services.append(service); service.delegate = self; service.resolve(withTimeout: 5)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(sender), let host = sender.hostName else { return }
        let id = sender.name + sender.domain
        televisions.removeAll { $0.id == id }; televisions.append(TV(id: id, name: sender.name, host: host))
        status = "Sélectionne la TV à contrôler."
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        televisions.removeAll { $0.id == service.name + service.domain }
        services.filter { $0 == service }.forEach { $0.stop(); $0.delegate = nil }
        services.removeAll { $0 == service }
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }
        deadline?.cancel(); status = "Recherche indisponible. Autorise le réseau local dans les réglages de l’iPhone, ou saisis l’IP."
    }
    deinit { deadline?.cancel(); browser?.stop(); services.forEach { $0.stop() } }
}
