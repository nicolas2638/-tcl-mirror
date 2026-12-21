import AppIntents
import Foundation
import SwiftUI
import Combine

@MainActor
final class RequestInbox: ObservableObject {
    static let shared = RequestInbox()
    @Published var pending: String?

    func open(_ url: URL) {
        if CaptureRules.accepts(url) { pending = "Lien"; return }
        guard url.isFileURL, url.pathExtension.lowercased() == "nicocapture" else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 100) < 64,
              let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 64), CaptureRules.acceptsFile(data) else { return }
        pending = "Fichier de demande"
    }
}

struct StartCaptureIntent: AppIntent {
    static var title: LocalizedStringResource = "Demander un enregistrement"
    static var description = IntentDescription("Ouvre Capture Nico pour confirmer une capture sur l’iPhone.")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        RequestInbox.shared.pending = "Raccourcis"
        return .result()
    }
}

struct CaptureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartCaptureIntent(),
            phrases: ["Enregistre mon écran avec \(.applicationName)", "Lance une capture avec \(.applicationName)"],
            shortTitle: "Demander une capture",
            systemImageName: "record.circle"
        )
    }
}

@main
struct CaptureNicoApp: App {
    @StateObject private var recorder = Recorder()
    @StateObject private var remote = Remote()
    @StateObject private var inbox = RequestInbox.shared
    @Environment(\.scenePhase) private var lifecycle

    var body: some Scene {
        WindowGroup {
            Home(recorder: recorder, remote: remote, inbox: inbox)
                .environment(\.locale, Locale(identifier: "fr_BE"))
                .preferredColorScheme(.dark)
                .tint(Palette.mint)
                .onOpenURL { inbox.open($0) }
                .onChange(of: lifecycle, initial: true) { _, state in
                    switch state {
                    case .active:
                        recorder.refresh()
                        if recorder.phase == .idle { remote.resume() }
                    case .background:
                        remote.suspend()
                    default: break
                    }
                }
        }
    }
}
