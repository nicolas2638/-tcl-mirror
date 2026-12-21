import Foundation
import Combine
import ScreenCaptureKit
import AVFoundation
import UIKit

struct Clip: Identifiable {
    let url: URL
    let created: Date
    let size: Int64
    var id: URL { url }
    var bytes: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

final class Recorder: NSObject, ObservableObject, SCStreamDelegate,
                      SCContentSharingPickerObserver, SCRecordingOutputDelegate {
    enum Phase: Equatable { case idle, choosing, starting, recording, saving }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message = ""
    @Published private(set) var startedAt = Date()
    @Published private(set) var clips: [Clip] = []
    @Published var sound = UserDefaults.standard.bool(forKey: "appSound") {
        didSet { UserDefaults.standard.set(sound, forKey: "appSound") }
    }
    @Published var compact = UserDefaults.standard.bool(forKey: "compact") {
        didSet { UserDefaults.standard.set(compact, forKey: "compact") }
    }
    @Published var limit = UserDefaults.standard.integer(forKey: "timeLimit") {
        didSet { UserDefaults.standard.set(limit, forKey: "timeLimit") }
    }
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var destination: URL?
    private var deadline: DispatchWorkItem?
    private var timeout: DispatchWorkItem?
    private var endReason: String?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var observing = false
    private let fm = FileManager.default
    private var directory: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Captures", isDirectory: true)
    }

    override init() {
        super.init()
        if !CaptureRules.limits.contains(limit) { limit = 0 }
        refresh()
    }

    // The movie currently being written and links to other files are excluded.
    func refresh() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                               options: [.skipsHiddenFiles])) ?? []
        clips = urls.compactMap { url -> Clip? in
            guard url.pathExtension.lowercased() == "mp4", url != destination,
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0 else { return nil }
            return Clip(url: url, created: values.creationDate ?? Date.distantPast, size: Int64(size))
        }.sorted { $0.created > $1.created }
    }

    func delete(_ item: Clip) {
        guard phase == .idle, clips.contains(where: { $0.id == item.id }) else { return }
        do { try fm.removeItem(at: item.url); message = "" }
        catch { message = "Suppression impossible. \(error.localizedDescription)" }
        refresh()
    }

    func request() {
        guard phase == .idle else { return }
        guard UIApplication.shared.applicationState == .active else {
            message = "Ouvre Capture Nico pour confirmer l’enregistrement."
            return
        }
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.showsCameraControl = false
        config.showsMicrophoneControl = false
        picker.defaultConfiguration = config
        picker.add(self)
        observing = true
        picker.isActive = true
        endReason = nil
        message = ""
        phase = .choosing
        picker.present()
    }

    func cancelPicker() {
        if phase == .choosing { reset("Demande annulée. Aucune vidéo créée.") }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            if stream == nil { self?.cancelPicker() }
        }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.phase == .choosing else { return }
            self.reset("Autorisation indisponible. \(error.localizedDescription)")
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                              for stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.phase == .choosing, stream == nil else { return }
            self.start(filter)
        }
    }

    private func start(_ filter: SCContentFilter) {
        phase = .starting
        guard !filter.isMicrophoneEnabled && !filter.isCameraEnabled else {
            reset("La caméra et le micro doivent rester coupés. Relance la demande.")
            return
        }
        let rect = filter.contentRect
        guard let (width, height) = CaptureRules.dimensions(width: Double(rect.width), height: Double(rect.height),
                      scale: Double(filter.pointPixelScale), compact: compact) else {
            reset("iOS n’a pas fourni la taille de l’écran. Réessaie.")
            return
        }
        do {
            var folder = directory
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var noBackup = URLResourceValues()
            noBackup.isExcludedFromBackup = true
            try folder.setResourceValues(noBackup)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "Capture-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6)).mp4"
            let file = folder.appendingPathComponent(name)
            let config = SCStreamConfiguration()
            config.width = width
            config.height = height
            config.capturesAudio = sound
            let capture = SCStream(filter: filter, configuration: config, delegate: self)
            let recording = SCRecordingOutputConfiguration()
            recording.outputURL = file
            recording.outputFileType = .mp4
            if recording.availableVideoCodecTypes.contains(.h264) { recording.videoCodecType = .h264 }
            let writer = SCRecordingOutput(configuration: recording, delegate: self)
            self.destination = file
            self.stream = capture
            self.output = writer
            try capture.addRecordingOutput(writer)
            watch(capture, seconds: 18)
            capture.startCapture { [weak self, weak capture] error in
                guard let error else { return }
                DispatchQueue.main.async {
                    guard let self, let capture, self.stream === capture, self.phase == .starting else { return }
                    self.reset("Impossible de démarrer. \(error.localizedDescription)")
                }
            }
        } catch { reset("Démarrage impossible. \(error.localizedDescription)") }
    }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.output === recordingOutput, self.phase == .starting else { return }
            self.timeout?.cancel()
            self.startedAt = Date()
            self.phase = .recording
            if self.limit > 0 {
                let writerID = ObjectIdentifier(recordingOutput)
                let scheduled = DispatchWorkItem { [weak self] in
                    guard let self, let active = self.output, ObjectIdentifier(active) == writerID else { return }
                    self.stop()
                }
                self.deadline = scheduled
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(self.limit), execute: scheduled)
            }
        }
    }

    func stop() {
        guard phase == .recording || phase == .starting, let capture = stream, let writer = output else { return }
        beginSaving(capture)
        do {
            try capture.removeRecordingOutput(writer)
            // While the output finalizes, stop the system stream as well.
            capture.stopCapture { _ in }
        } catch {
            endReason = error.localizedDescription
            capture.stopCapture { _ in }
        }
    }

    private func beginSaving(_ capture: SCStream) {
        guard phase != .saving else { return }
        phase = .saving
        deadline?.cancel()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finaliser la capture") { [weak self] in
            DispatchQueue.main.async { self?.endBackgroundTask() }
        }
        watch(capture, seconds: 18)
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func watch(_ capture: SCStream, seconds: Double) {
        timeout?.cancel()
        let job = DispatchWorkItem { [weak self, weak capture] in
            guard let self, let capture, self.stream === capture else { return }
            if self.phase == .starting {
                self.endReason = "iOS n’a pas confirmé le démarrage."
                self.stop()
            } else if self.phase == .saving {
                capture.stopCapture { _ in }
                self.reset("Fin de capture non confirmée. Vérifie la vidéo dans Fichiers. " + (self.endReason ?? ""))
            }
        }
        timeout = job
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: job)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stream === stream else { return }
            self.endReason = error.localizedDescription
            self.beginSaving(stream)
        }
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.output === recordingOutput else { return }
            self.stream?.stopCapture { _ in }
            self.reset("Capture interrompue. \(error.localizedDescription)")
        }
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.output === recordingOutput, let file = self.destination else { return }
            if self.phase != .saving { self.stream?.stopCapture { _ in } }
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            self.reset(bytes > 0 ? "Vidéo enregistrée dans Fichiers › Capture Nico › Captures."
                                 : "Aucune vidéo utilisable. Essaie une autre fenêtre.")
        }
    }

    private func reset(_ text: String) {
        deadline?.cancel()
        timeout?.cancel()
        timeout = nil
        deadline = nil
        if observing {
            let picker = SCContentSharingPicker.shared
            picker.remove(self)
            picker.isActive = false
            observing = false
        }
        stream = nil
        output = nil
        destination = nil
        phase = .idle
        message = text
        refresh()
        endBackgroundTask()
    }
}
