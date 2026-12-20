import SwiftUI
import WebKit
import AVKit

struct Panneau: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    @State private var confirmErase = false
    var title: String {
        switch browser.panel {
        case .address: return "Ouvrir une page"
        case .local: return "Lien vidéo"
        case .help: return "Bien démarrer"
        case .player: return "Lecteur"
        case .remote: return "Lecture sur TV"
        case .tabs: return "Onglets privés"
        case .videos: return "Diffuser"
        case nil: return ""
        }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(title).font(.system(size:25,weight:.bold,design:.rounded))
                Spacer()
                Key("xmark.circle.fill","Fermer") { browser.panel = nil }.disabled(cinema.pip)
            }.padding(.horizontal,18).padding(.top,18).padding(.bottom,5)
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    switch browser.panel {
                    case .tabs: tabs
                    case .help: help
                    case .local: Saisie(isFilm:true)
                    case .address: Saisie(isFilm:false)
                    case .player: PlayerPanel()
                    case .videos: SourcesPanel()
                    case .remote: CastPanel()
                    case nil: EmptyView()
                    }
                }.frame(maxWidth:620).padding(18).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
        }
        .confirmationDialog("Fermer tous les onglets et effacer la session web ?",isPresented:$confirmErase,titleVisibility:.visible) {
            Button("Fermer et effacer",role:.destructive) { browser.erase(); browser.panel = nil }
            Button("Annuler",role:.cancel) {}
        }
    }
    @ViewBuilder var tabs: some View {
        FullAction(title:"Nouvel onglet", icon:"plus",prominent:true) {
            browser.select(nil)
            browser.panel = .address
        }
        if browser.current != nil {
            FullAction(title:"Autoriser une fenêtre pendant 30 s",icon:"macwindow.badge.plus") {
                browser.allowNextWindow()
                browser.panel = nil
            }
            Text("Si le site bloque à l’ouverture du film, utilise cette option puis relance-le. Le site peut aussi ouvrir une publicité.")
                .font(.footnote).foregroundStyle(Color.softAir)
        }
        ForEach(browser.tabs) { tab in
            HStack {
                Button {
                    browser.select(tab)
                    browser.panel = nil
                } label: {
                    HStack {
                        Image(systemName:tab.id == browser.selected ? "checkmark.circle.fill":"globe")
                            .foregroundStyle(Color.mintAir)
                        VStack(alignment:.leading,spacing:5) {
                            Text(tab.title).font(.headline).lineLimit(2)
                            Text(tab.web.url?.host ?? "Page intégrée").foregroundStyle(Color.softAir).font(.caption).lineLimit(1)
                        }
                        Spacer()
                    }.padding(.leading,14).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Key("xmark","Fermer cet onglet") { browser.close(tab) }
            }.padding(.vertical,9).surface(16)
        }
        Button("Fermer tous les onglets et effacer la session",role:.destructive) { confirmErase = true }
            .font(.subheadline).padding(.vertical,10)
    }
    @ViewBuilder var help: some View {
        InfoBox("airplayvideo","AirPlay vidéo","Lance le film puis touche Diffuser. Choisis Ouvrir dans le lecteur et touche l’icône AirPlay à droite. Après confirmation sur la TV, tu peux réduire le lecteur ou quitter l’app sans la fermer de force.")
        InfoBox("tv","TV autonome","Avec Google Cast, la TV reçoit le lien du film et le lit directement. Elle doit avoir Internet pour une vidéo en ligne. Un lien privé, temporaire ou protégé peut échouer. Aucun cookie de navigation n’est envoyé.")
        InfoBox("square.on.square","Plusieurs onglets","Les liens vers un lecteur peuvent ouvrir un autre onglet. Le carré numéroté permet de revenir au précédent ou d’autoriser une fenêtre automatique pendant 30 secondes. Quand le lecteur natif est actif, arrête-le pour relancer les vidéos dans les pages.")
        InfoBox("wifi","Réseau et lecture","Connecte les appareils au même réseau. Si le test local fonctionne seul, vérifie la connexion de la TV et le format du film. Un autre média sur l’iPhone peut interrompre AirPlay.")
        InfoBox("lock","Confidentialité","La session web est temporaire. Une recherche est envoyée à DuckDuckGo. Un lien vidéo peut contenir un accès privé. Envoie-le uniquement à une TV de confiance. La découverte Google Cast demande l’accès au réseau local.")
        Text("AirLecteur 1.0   ·   iPhone").font(.caption).foregroundStyle(Color.softAir)
    }
}

struct InfoBox: View {
    let icon: String
    let title: String
    let text: String
    init(_ icon:String,_ title:String,_ text:String) { self.icon = icon; self.title = title; self.text = text }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Label(title,systemImage:icon).font(.headline).foregroundStyle(Color.mintAir)
            Text(text).font(.subheadline).foregroundStyle(Color.softAir).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(17).surface()
    }
}
struct Saisie: View {
    let isFilm: Bool
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    @State private var value = ""
    @State private var warning: String?
    @FocusState private var editing: Bool
    private func submit(new: Bool, cast: Bool = false) {
        let target = isFilm ? Film.network(value) : Film.address(value)
        guard let link = target else {
            warning = isFilm ? "Colle le lien complet du film qui commence par https:// ou http://." : "Vérifie l’adresse du site."
            return
        }
        let direct = isFilm || ["mp4","m4v","mov","m3u8"].contains(link.pathExtension.lowercased())
        if direct {
            let f = Film(url:link,name:link.host ?? "Lien vidéo")
            if cast {
                tv.choose(f)
                browser.panel = .remote
            } else {
                cinema.start(f)
                browser.panel = .player
            }
        } else {
            browser.panel = nil
            browser.open(link,new:new)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Image(systemName:isFilm ? "link":"magnifyingglass").foregroundStyle(Color.softAir)
                TextField(isFilm ? "https://…/film.mp4" : "Adresse ou recherche",text:$value)
                    .focused($editing).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(isFilm ? .URL:.webSearch).submitLabel(.go)
                    .onSubmit { submit(new:false) }
                if !value.isEmpty {
                    Key("xmark.circle.fill","Effacer l’adresse") { value = "" }
                }
            }.padding(.horizontal,13).frame(minHeight:56).surface(16)
            if let warning { Text(warning).font(.subheadline).foregroundStyle(.orange) }
            FullAction(title:isFilm ? "Ouvrir dans le lecteur":"Ouvrir",icon:isFilm ? "play.fill":"arrow.right",prominent:true) {
                submit(new:false)
            }
            if isFilm {
                FullAction(title:"TV autonome · Google Cast", icon:"tv") { submit(new:false,cast:true) }
                Text("Utilise un lien vidéo direct. Si tu as l’adresse d’une page, ouvre-la dans le navigateur.").font(.subheadline).foregroundStyle(Color.softAir)
            } else {
                if browser.current != nil {
                    FullAction(title:"Ouvrir dans un autre onglet",icon:"plus.square.on.square") { submit(new:true) }
                }
                Label("Recherche avec DuckDuckGo",systemImage:"magnifyingglass").font(.footnote).foregroundStyle(Color.softAir)
            }
        }
        .onAppear {
            if !isFilm, let link = browser.current?.web.url, ["http","https"].contains(link.scheme ?? "") { value = link.absoluteString }
            editing = true
        }
    }
}

struct SourcesPanel: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    var body: some View {
        if browser.protectPlayback {
            InfoBox("play.circle","Le lecteur est actif","Les vidéos des onglets sont suspendues pour éviter un double son. Reviens au lecteur ou arrête-le pour changer de film.")
            FullAction(title:"Revenir au lecteur",icon:"play.fill",prominent:true) { browser.panel = .player }
            FullAction(title:"Arrêter le lecteur",icon:"stop.fill") { cinema.stop() }
        } else {
            if browser.films.isEmpty {
                InfoBox("play.rectangle","Aucune vidéo détectée","Lance la vidéo sur le site. Si un nouvel onglet s’ouvre, reste sur celui du film et réessaie. Certains sites imposent leur propre lecteur.")
            }
            ForEach(browser.films) { film in
                VStack(alignment:.leading,spacing:12) {
                    HStack(spacing:9) {
                        Image(systemName:film.playing ? "waveform":"play.rectangle").foregroundStyle(Color.mintAir)
                        Text(film.name).font(.headline).lineLimit(2)
                    }
                    Text(film.detail).font(.caption).foregroundStyle(Color.softAir)
                    if film.transferable {
                        FullAction(title:"Ouvrir dans le lecteur",icon:"airplayvideo",prominent:true) {
                            cinema.start(film)
                            browser.panel = .player
                        }
                        FullAction(title:"TV autonome · Google Cast",icon:"tv") {
                            tv.choose(film)
                            browser.panel = .remote
                        }
                    } else if !film.restricted {
                        Text("Ce lecteur ne fournit pas de lien vidéo direct. Essaie AirPlay sur la page en touchant le bouton vert qui apparaîtra sur le lecteur.")
                            .font(.subheadline).foregroundStyle(Color.softAir)
                    }
                    if !film.restricted {
                        Button("Afficher AirPlay dans la page") {
                            browser.panel = nil
                            browser.showWebPicker(film)
                        }.font(.subheadline.bold()).padding(.vertical,6)
                    } else {
                        Text("Utilise les commandes de diffusion du site.").foregroundStyle(Color.softAir)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(15)
                    .background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:21))
            }
            FullAction(title:"Rechercher les vidéos",icon:"arrow.clockwise") { browser.current?.refresh() }
        }
        FullAction(title:"Coller un lien vidéo",icon:"link") { browser.panel = .local }
    }
}
