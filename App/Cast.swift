import SwiftUI
import GoogleCast

final class AirDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        let discovery = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let setup = GCKCastOptions(discoveryCriteria: discovery)
        setup.disableAnalyticsLogging = true
        setup.startDiscoveryAfterFirstTapOnCastButton = true
        GCKCastContext.setSharedInstanceWith(setup)
        return true
    }
}

struct CastIcon: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: CGRect(x:0,y:0,width:46,height:46))
        button.tintColor = UIColor(Color.mintAir)
        return button
    }
    func updateUIView(_ uiView: GCKUICastButton, context: Context) {}
}

@MainActor
final class Tele: NSObject, ObservableObject, GCKRequestDelegate {
    @Published var proposed: Film?
    @Published private(set) var current: Film?
    @Published private(set) var device: String?
    @Published private(set) var busy = false
    @Published private(set) var playing = false
    @Published private(set) var message: String?
    private var request: GCKRequest?
    private var expiry: Date?
    private var client: GCKRemoteMediaClient? {
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient
    }
    func choose(_ f: Film) {
        proposed = f
        message = nil
        update()
    }
    func send(_ f: Film) {
        guard let link = f.url, !f.local, f.transferable, let client else {
            message = "Choisis une TV Google Cast et une vidéo web compatible."
            return
        }
        let info = GCKMediaInformationBuilder(contentURL:link)
        info.streamType = .buffered
        info.contentType = f.type
        let load = GCKMediaLoadRequestDataBuilder()
        load.mediaInformation = info.build()
        load.autoplay = NSNumber(value:true)
        if f.time > 0 { load.startTime = f.time }
        current = f
        message = nil
        busy = true
        playing = false
        expiry = Date().addingTimeInterval(32)
        request = client.loadMedia(with:load.build())
        request?.delegate = self
    }
    func update() {
        let manager = GCKCastContext.sharedInstance().sessionManager
        guard manager.hasConnectedSession(), let session = manager.currentCastSession else {
            device = nil
            playing = false
            if busy, let deadline = expiry, Date() > deadline { fail() }
            return
        }
        device = session.device.friendlyName ?? "TV connectée"
        guard let f = current else { return }
        let status = client?.mediaStatus
        let same = status?.mediaInformation?.contentID == f.url?.absoluteString
        if same, let state = status?.playerState, state == .playing || state == .paused {
            busy = false
            expiry = nil
            playing = state == .playing
            message = nil
            if proposed?.id == f.id { proposed = nil }
        } else if busy, let deadline = expiry, Date() > deadline {
            fail()
        } else if !busy && (status?.playerState == .idle || !same) {
            current = nil
            playing = false
        }
    }
    nonisolated func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        let token = ObjectIdentifier(request)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.request, ObjectIdentifier(active) == token else { return }
            self.fail()
        }
    }
    private func fail() {
        proposed = current
        current = nil
        busy = false
        playing = false
        expiry = nil
        message = "La TV n’a pas confirmé la lecture. Vérifie son accès Internet et le format du film. Le site peut exiger une connexion."
    }
    func toggle() {
        guard current != nil, !busy else { return }
        if playing { _ = client?.pause() } else { _ = client?.play() }
    }
    func stop() {
        if current != nil { _ = client?.stop() }
        request = nil
        current = nil
        proposed = nil
        expiry = nil
        playing = false
        busy = false
        message = nil
    }
}
