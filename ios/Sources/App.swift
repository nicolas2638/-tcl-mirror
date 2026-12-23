import SwiftUI
import Network

@main struct TCLMirrorApp:App {
    var body:some Scene{WindowGroup{TCLRootView().preferredColorScheme(.dark)}}
}

final class Discovery:NSObject,ObservableObject,NetServiceBrowserDelegate,NetServiceDelegate {
    struct TV:Identifiable{let id:String;let name:String;let host:String;let port:Int}
    @Published var televisions:[TV]=[]
    @Published var message="Recherche des récepteurs TCL Mirror…"
    private let browser=NetServiceBrowser()
    private var services:[NetService]=[]
    override init(){super.init();browser.delegate=self;browser.searchForServices(ofType:"_tclmirror._tcp.",inDomain:"local.")}
    func netServiceBrowser(_ browser:NetServiceBrowser,didFind service:NetService,moreComing:Bool){services.append(service);service.delegate=self;service.resolve(withTimeout:5)}
    func netServiceDidResolveAddress(_ sender:NetService){guard let host=sender.hostName,sender.port>0 else{return};let id=sender.name+sender.domain;televisions.removeAll{$0.id==id};televisions.append(TV(id:id,name:sender.name,host:host,port:sender.port));message="Sélectionne ta télévision."}
    func netServiceBrowser(_ browser:NetServiceBrowser,didRemove service:NetService,moreComing:Bool){let id=service.name+service.domain;televisions.removeAll{$0.id==id};services.removeAll{$0==service}}
    func netServiceBrowser(_ browser:NetServiceBrowser,didNotSearch errorDict:[String:NSNumber]){message="Recherche indisponible. Autorise le réseau local ou saisis l’adresse TV."}
    deinit{browser.stop();services.forEach{$0.stop()}}
}

struct MirrorView:View {
    @StateObject private var discovery=Discovery()
    @ObservedObject var capture: CaptureController
    @AppStorage("mirrorHost") private var host=""
    @AppStorage("mirrorPort") private var port=""
    @State private var code=""
    @State private var profile=1
    @State private var fps=30
    @State private var sound=true
    var body:some View {
        NavigationStack {
            Form {
                Section("Télévision") {
                    Text(discovery.message).foregroundStyle(.secondary)
                    ForEach(discovery.televisions){tv in
                        Button { host=tv.host;port=String(tv.port) } label: {
                            HStack { Text(tv.name); Spacer(); if host==tv.host { Image(systemName:"checkmark.circle.fill") } }
                        }
                    }
                    TextField("Code TV à 4 chiffres",text:$code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .autocorrectionDisabled()
                        .onChange(of:code) { _, value in
                            let digits=String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                            if digits != value { code=digits }
                        }
                    Text("Ouvre la nouvelle application TCL Mirror sur la TV, puis entre ses 4 chiffres. Ce code est différent du code de la télécommande.")
                        .font(.footnote).foregroundStyle(.secondary)
                    DisclosureGroup("Connexion manuelle") {
                        TextField("Adresse indiquée sur la TV",text:$host).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Port indiqué sur la TV",text:$port).keyboardType(.numberPad)
                    }
                }.disabled(capture.busy)
                Section("Image et son") {
                    Picker("Qualité",selection:$profile){Text("720p · réseau lent").tag(0);Text("1080p · qualité").tag(1);Text("Jusqu’à 4K · selon la TV").tag(2)}
                    Picker("Cadence cible",selection:$fps){Text("30 images/s").tag(30);Text("60 images/s · selon la TV").tag(60)}
                    Toggle("Son des applications sur la TV",isOn:$sound)
                    Text("La taille et la cadence s’adaptent à la TV. La recopie conserve la définition disponible sur l’iPhone. Certaines applications protègent leur image ou leur son.").font(.footnote).foregroundStyle(.secondary)
                }.disabled(capture.busy)
                Section {
                    if capture.busy {Button("Arrêter",role:.destructive){capture.stop()}}
                    else {Button("Associer et partager l’écran entier"){
                        guard let p=UInt16(port),p>0,!host.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{capture.status="Vérifie l’adresse et le port affichés sur la TV.";return}
                        capture.begin(endpoint:.hostPort(host:NWEndpoint.Host(host.trimmingCharacters(in:.whitespacesAndNewlines)),port:NWEndpoint.Port(rawValue:p)!),code:code,longEdge:profile==0 ? 1280 : (profile==2 ? 3840 : 1920),fps:fps,audio:sound)
                    }.tint(.green)}
                    Text(capture.status).accessibilityLabel("État : "+capture.status)
                    if !capture.lastDiagnostic.isEmpty {
                        DisclosureGroup("Diagnostic de la dernière session"){
                            Text(capture.lastDiagnostic).font(.footnote).textSelection(.enabled)
                        }
                    }
                }
                Section("TCL Mirror 0.3.2 · test") {Text("Ouvre le récepteur TCL Mirror sur la télévision. Autorise l’écran entier et attends la première image. Retourne ensuite à l’accueil sans forcer la fermeture de TCL Mirror. Les deux appareils doivent partager le réseau local.").font(.footnote)}
            }.navigationTitle("TCL Mirror")
            .onReceive(discovery.$televisions) { televisions in
                // A receiver chooses a new port when restarted. Refresh it from Bonjour
                // even when a previous TV address is already remembered.
                guard !capture.busy else { return }
                if let tv=televisions.first(where: { $0.host==host }) {
                    port=String(tv.port)
                } else if host.isEmpty,televisions.count==1,let tv=televisions.first {
                    host=tv.host;port=String(tv.port)
                }
            }
        }
    }
}
