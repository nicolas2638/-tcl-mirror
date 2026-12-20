import SwiftUI
import AVKit
import WebKit

struct PlayerPanel: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    var body: some View {
        if let f = cinema.film {
            Text(f.name).font(.headline).lineLimit(2)
            FilmScreen(model:cinema)
                .aspectRatio(16.0/9.0,contentMode:.fit)
                .background(Color.black).clipShape(RoundedRectangle(cornerRadius:18))
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text(cinema.external ? "AirPlay vidéo actif" : "Choisir un écran")
                        .font(.headline).foregroundStyle(Color.mintAir)
                    Text(cinema.external ? (cinema.route.isEmpty ? "Lecture externe" : cinema.route)
                         : cinema.route.isEmpty ? "Touche l’icône AirPlay à droite." : "Sortie audio · " + cinema.route + "\nVidéo non confirmée")
                        .font(.subheadline).foregroundStyle(Color.softAir)
                }
                Spacer()
                RouteButton().frame(width:56,height:56).background(Color.white.opacity(0.10),in:Circle())
            }.padding(16).surface()
            if cinema.preparing { HStack { ProgressView(); Text("Ouverture de la vidéo…").font(.subheadline) } }
            if let error = cinema.error {
                Text(error).font(.subheadline).foregroundStyle(.orange)
                FullAction(title:"Réessayer",icon:"arrow.clockwise") { cinema.resume() }
            } else {
                HStack(spacing:18) {
                    Spacer()
                    Key("gobackward.15","Reculer de 15 secondes") { cinema.jump(-15) }
                    Key(cinema.playing ? "pause.fill":"play.fill",cinema.playing ? "Pause":"Lecture") { cinema.toggle() }
                        .frame(width:54,height:54).foregroundStyle(Color.inkAir).background(Color.mintAir,in:Circle())
                    Key("goforward.15","Avancer de 15 secondes") { cinema.jump(15) }
                    Spacer()
                }
                Text("Une fois la vidéo sur la TV, tu peux changer d’app. Lancer un autre média sur l’iPhone peut interrompre AirPlay.")
                    .font(.subheadline).foregroundStyle(Color.softAir)
                FullAction(title:"Réduire le lecteur",icon:"chevron.down") { browser.panel = nil }.disabled(cinema.pip)
            }
            if !f.local {
                FullAction(title:"TV autonome · Google Cast",icon:"tv") {
                    var copy = f
                    let pos = cinema.player.currentTime().seconds
                    if pos.isFinite && pos > 0 { copy.time = pos }
                    tv.choose(copy)
                    browser.panel = .remote
                }
            }
            Button(role:.destructive) {
                cinema.stop()
                browser.panel = nil
            } label: {
                Label("Arrêter la lecture",systemImage:"stop.fill").frame(maxWidth:.infinity,minHeight:44)
            }
        }
    }
}

struct CastPanel: View {
    @EnvironmentObject var browser: Browser
    @EnvironmentObject var cinema: Lecteur
    @EnvironmentObject var tv: Tele
    var body: some View {
        HStack {
            VStack(alignment:.leading,spacing:6) {
                Text(tv.device ?? "Choisir une TV").font(.headline).lineLimit(2)
                Text(tv.device == nil ? "Touche l’icône Cast à droite." : "Google Cast connecté")
                    .foregroundStyle(Color.softAir).font(.subheadline)
            }
            Spacer()
            CastIcon().frame(width:54,height:54).background(Color.white.opacity(0.09),in:Circle())
        }.padding(16).surface()
        if let msg = tv.message { Text(msg).foregroundStyle(.orange).font(.subheadline) }
        if let f = tv.proposed, !tv.busy {
            Text(f.name).font(.headline).lineLimit(2)
            Text(f.detail).font(.caption).foregroundStyle(Color.softAir)
            Text("La TV lira le lien vidéo directement. Envoie-le uniquement à une TV de confiance. Pour un film en ligne, la TV doit avoir Internet.")
                .font(.subheadline).foregroundStyle(Color.softAir)
            FullAction(title:"Lancer sur la TV",icon:"play.fill",prominent:true) {
                if cinema.film != nil { cinema.stop() }
                browser.current?.web.pauseAllMediaPlayback(completionHandler:nil)
                tv.send(f)
            }.disabled(tv.device == nil).opacity(tv.device == nil ? 0.45 : 1)
        }
        if let f = tv.current {
            if tv.busy {
                HStack { ProgressView(); Text("En attente de la TV…") }
            } else {
                Label(f.name,systemImage:"tv").font(.headline).lineLimit(2)
                FullAction(title:tv.playing ? "Pause":"Lecture",icon:tv.playing ? "pause.fill":"play.fill") {
                    tv.toggle()
                }.disabled(tv.device == nil)
                FullAction(title:"Continuer sur l’iPhone",icon:"chevron.down") { browser.panel = nil }
            }
            Button(role:.destructive) { tv.stop(); browser.panel = nil } label: {
                Label("Arrêter sur la TV",systemImage:"stop.fill").frame(maxWidth:.infinity,minHeight:44)
            }
        }
        InfoBox("wifi","TV autonome","Utilise le même réseau Wi-Fi. Si ta TV ne propose qu’AirPlay, choisis Ouvrir dans le lecteur sur l’écran Diffuser.")
    }
}
