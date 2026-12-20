import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

@MainActor
final class Lecteur: NSObject, ObservableObject {
    let player = AVPlayer()
    @Published var film: Film?
    @Published var external = false
    @Published var playing = false
    @Published var preparing = false
    @Published var error: String?
    @Published var route = ""
    @Published var pip = false
    weak var browser: Browser?
    private var itemObserver: NSKeyValueObservation?
    private var airObserver: NSKeyValueObservation?
    private var stateObserver: NSKeyValueObservation?
    private var endHandler: NSObjectProtocol?
    private var couldResume = false
    private var fileLease: URL?
    private var token: Any?

    override init() {
        super.init()
        player.allowsExternalPlayback = true
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        airObserver = player.observe(\.isExternalPlaybackActive, options:[.initial,.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.routeChanged() }
        }
        stateObserver = player.observe(\.timeControlStatus, options:[.initial,.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.updateStatus() }
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(interrupt(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(stalled(_:)), name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil)
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let change = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = change.positionTime
            Task { @MainActor in self?.seek(t) }
            return .success
        }
        token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5,preferredTimescale: 1),queue:.main) { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
    }
    private func publish() {
        guard film != nil, let item = player.currentItem, item.status == .readyToPlay else { return }
        var values: [String:Any] = [MPMediaItemPropertyTitle:"AirLecteur",
            MPNowPlayingInfoPropertyPlaybackRate:player.rate]
        if item.duration.seconds.isFinite { values[MPMediaItemPropertyPlaybackDuration] = max(0,item.duration.seconds) }
        if player.currentTime().seconds.isFinite {
            values[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0,player.currentTime().seconds)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = values
    }
    private func updateStatus() {
        playing = player.timeControlStatus == .playing
        preparing = film != nil && error == nil && (player.currentItem?.status == .unknown || player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        publish()
    }
    @objc private func routeChanged() {
        external = film != nil && player.isExternalPlaybackActive
        let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
        route = port?.portType == .airPlay ? (port?.portName ?? "AirPlay") : ""
    }
    @objc private func interrupt(_ n: Notification) {
        guard let x = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        if x == AVAudioSession.InterruptionType.began.rawValue {
            couldResume = playing
        } else {
            let flags = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if couldResume && AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume) { resume() }
            couldResume = false
        }
    }
    @objc private func stalled(_ n: Notification) {
        if let item = n.object as? AVPlayerItem, item === player.currentItem { failed() }
    }
    private func failed() {
        error = "Le lecteur ne peut pas ouvrir ce flux. Il peut exiger la session du site, un autre format ou un accès Internet sur la TV."
        preparing = false
        playing = false
        browser?.suspend(false)
    }
    private func activate() -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode:.moviePlayback)
            try session.setActive(true)
            return true
        } catch {
            self.error = "Lecture interrompue par une autre app. Réessaie après l’avoir mise en pause."
            return false
        }
    }
    func start(_ f: Film) {
        guard f.transferable, let url = f.url else { return }
        stop(deactivate:false)
        film = f
        if f.local && url.startAccessingSecurityScopedResource() { fileLease = url }
        guard activate() else { return }
        browser?.suspend(true)
        let item = AVPlayerItem(url:url)
        preparing = true
        itemObserver = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _,_ in
            DispatchQueue.main.async {
                guard let self, let item, self.player.currentItem === item else { return }
                if item.status == .failed { self.failed() }
                if item.status == .readyToPlay { self.updateStatus() }
            }
        }
        endHandler = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object:item, queue:.main) { [weak self] _ in
            Task { @MainActor in self?.updateStatus() }
        }
        player.replaceCurrentItem(with:item)
        if f.time > 1 { player.seek(to:CMTime(seconds:f.time, preferredTimescale:600)) }
        player.play()
        routeChanged()
    }
    func stop(deactivate: Bool = true) {
        itemObserver = nil
        if let h = endHandler { NotificationCenter.default.removeObserver(h); endHandler = nil }
        player.pause()
        player.replaceCurrentItem(with:nil)
        fileLease?.stopAccessingSecurityScopedResource()
        fileLease = nil
        film = nil
        playing = false
        preparing = false
        external = false
        couldResume = false
        pip = false
        route = ""
        error = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        browser?.suspend(false)
        if deactivate { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) }
    }
    func resume() {
        guard let f = film else { return }
        if error != nil { start(f); return }
        guard activate() else { return }
        if let item = player.currentItem, item.duration.seconds.isFinite,
           item.currentTime().seconds >= item.duration.seconds - 0.1 { seek(0) }
        player.play()
    }
    func toggle() {
        if player.timeControlStatus == .paused { resume() }
        else { player.pause() }
    }
    func seek(_ s: Double) {
        guard let item = player.currentItem, s.isFinite, item.duration.seconds.isFinite else { return }
        player.seek(to:CMTime(seconds: max(0,min(s,item.duration.seconds)), preferredTimescale:600))
    }
    func jump(_ s: Double) { seek(player.currentTime().seconds + s) }
}

struct RouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = true
        v.tintColor = .white
        v.activeTintColor = UIColor(Color.mintAir)
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct FilmScreen: UIViewControllerRepresentable {
    @ObservedObject var model: Lecteur
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let v = AVPlayerViewController()
        v.updatesNowPlayingInfoCenter = false
        v.player = model.player
        v.allowsPictureInPicturePlayback = true
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== model.player { vc.player = model.player }
    }
    class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        weak var owner: Lecteur?
        init(_ value: Lecteur) { owner = value }
        func playerViewControllerDidStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor [weak self] in self?.owner?.pip = true }
        }
        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor [weak self] in self?.owner?.pip = false }
        }
        func playerViewController(_ playerViewController: AVPlayerViewController,
             restoreUserInterfaceForPictureInPictureStopWithCompletionHandler handler: @escaping (Bool) -> Void) {
            handler(true)
        }
    }
}
