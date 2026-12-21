import SwiftUI
import QuickLook
import UIKit

enum Palette {
    static let ink = Color(red: 0.036, green: 0.057, blue: 0.115)
    static let surface = Color(red: 0.082, green: 0.11, blue: 0.176)
    static let muted = Color(red: 0.70, green: 0.76, blue: 0.84)
    static let mint = Color(red: 0.40, green: 0.92, blue: 0.81)
    static let coral = Color(red: 1.0, green: 0.37, blue: 0.33)
}

private struct Dial: View {
    @ObservedObject var recorder: Recorder
    let press: () -> Void
    @Environment(\.accessibilityReduceMotion) var noMotion

    private var running: Bool { recorder.phase == .recording }
    private var waiting: Bool { recorder.phase == .saving || recorder.phase == .starting || recorder.phase == .choosing }
    var body: some View {
        Button(action: press) {
            ZStack {
                Circle().fill(RadialGradient(colors: [Palette.coral.opacity(0.27), .clear], center: .center,
                                             startRadius: 28, endRadius: 110))
                Circle().stroke(Color.white.opacity(0.13), lineWidth: 1).padding(10)
                ForEach(0..<60, id: \.self) { mark in
                    Capsule().fill(mark % 5 == 0 ? Palette.mint : Color.white.opacity(0.24))
                        .frame(width: 2, height: mark % 5 == 0 ? 10 : 4)
                        .offset(y: -87).rotationEffect(.degrees(Double(mark) * 6))
                }
                Circle().fill(Palette.surface).frame(width: 142, height: 142)
                    .overlay { Circle().stroke(.white.opacity(0.25), lineWidth: 2) }
                if waiting {
                    ProgressView().tint(.white).controlSize(.large)
                } else {
                    RoundedRectangle(cornerRadius: running ? 13 : 60, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.56, blue: 0.35), Palette.coral,
                                                       Color(red: 0.89, green: 0.16, blue: 0.32)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: running ? 58 : 117, height: running ? 58 : 117)
                        .shadow(color: Palette.coral.opacity(0.34), radius: 15)
                        .animation(noMotion ? nil : .spring(duration: 0.3), value: running)
                }
            }.frame(width: 212, height: 212).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(waiting)
        .accessibilityLabel(running ? "Arrêter et sauvegarder" : "Demander une capture d’écran vidéo")
    }
}

struct Home: View {
    @ObservedObject var recorder: Recorder
    @ObservedObject var remote: Remote
    @ObservedObject var inbox: RequestInbox
    @State private var showCommands = false
    @State private var toDelete: Clip?
    @State private var preview: URL?
    @State private var source = ""
    @State private var confirm = false
    @Environment(\.scenePhase) var scenePhase

    private var idle: Bool { recorder.phase == .idle }
    private var title: String {
        switch recorder.phase {
        case .idle: return "Prêt à enregistrer"
        case .choosing: return "Autorisation iOS"
        case .starting: return "Démarrage…"
        case .recording: return "Enregistrement"
        case .saving: return "Enregistrement du fichier…"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    status
                    if idle { controls }
                    if !recorder.message.isEmpty || !remote.message.isEmpty {
                        Text(remote.message.isEmpty ? recorder.message : remote.message)
                            .font(.subheadline).foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center).accessibilityAddTraits(.updatesFrequently)
                    }
                    if idle && remote.deadline != nil {
                        Button("Fermer l’écoute du PC") { remote.close() }
                    }
                    if idle { library }
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 20).padding(.bottom, 28).frame(maxWidth: .infinity)
            }
            .background(Palette.ink.ignoresSafeArea())
            .navigationTitle("Capture Nico")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { showCommands = true }) { Image(systemName: "bolt.horizontal.circle") }
                        .accessibilityLabel("Commandes et connexion au PC").disabled(!idle)
                }
            }
            .sheet(isPresented: $showCommands, onDismiss: handleInbox) {
                Commands(remote: remote)
            }
            .quickLookPreview($preview)
            .alert("Demande de capture", isPresented: $confirm) {
                Button("Continuer") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { begin() } }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("\(source) souhaite ouvrir le sélecteur d’iOS. Vérifie ton écran avant de confirmer. La vidéo restera sur ton iPhone.")
            }
            .alert("Supprimer cette vidéo ?", isPresented: Binding(get: { toDelete != nil },
                                  set: { if !$0 { toDelete = nil } }), presenting: toDelete) { item in
                Button("Supprimer", role: .destructive) { recorder.delete(item) }
                Button("Annuler", role: .cancel) {}
            } message: { item in Text(item.url.lastPathComponent) }
            .onChange(of: remote.prompt) { _, requested in
                if requested { remote.prompt = false; inbox.pending = "PC associé via TRIGGERcmd" }
            }
            .onChange(of: inbox.pending, initial: true) { _, _ in handleInbox() }
            .onChange(of: scenePhase) { _, value in if value == .active { handleInbox() } }
        }
    }

    private func handleInbox() {
        guard let request = inbox.pending, scenePhase == .active else { return }
        if showCommands { showCommands = false; return }
        inbox.pending = nil
        guard idle, !confirm, toDelete == nil, preview == nil else { return }
        remote.close()
        source = request
        confirm = true
    }

    private func begin() {
        guard idle else { return }
        remote.close()
        recorder.request()
    }

    private var status: some View {
        VStack(spacing: 7) {
            Label(recorder.phase == .recording ? "EN COURS" : "SUR CET IPHONE",
                  systemImage: recorder.phase == .recording ? "record.circle.fill" : "lock.shield")
            .font(.caption.bold()).tracking(1.3)
            .foregroundStyle(recorder.phase == .recording ? Palette.coral : Palette.mint)
            .padding(.top, 14)
            Dial(recorder: recorder) { if idle { begin() } else { recorder.stop() } }
            if recorder.phase == .recording {
                TimelineView(.periodic(from: recorder.startedAt, by: 1)) { context in
                    Text(CaptureRules.clock(context.date.timeIntervalSince(recorder.startedAt)))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                }
                Text("Touche le carré pour arrêter et sauvegarder.")
                    .foregroundStyle(Palette.muted).font(.subheadline)
            } else {
                Text(title).font(.title2.bold())
                if idle {
                    Text("Touche le cercle, puis confirme dans iOS.")
                        .foregroundStyle(Palette.muted).font(.subheadline)
                }
                if recorder.phase == .choosing { Button("Annuler la demande") { recorder.cancelPicker() } }
                if recorder.phase == .starting { Button("Arrêter") { recorder.stop() } }
            }
        }.multilineTextAlignment(.center)
    }

    private var controls: some View {
        VStack(spacing: 9) {
            HStack {
                Label("Qualité", systemImage: "viewfinder")
                Spacer()
                Picker("Qualité", selection: $recorder.compact) {
                    Text("Écran").tag(false)
                    Text("Compacte").tag(true)
                }.labelsHidden().pickerStyle(.menu)
            }
            Divider()
            Toggle(isOn: $recorder.sound) { Label("Son des apps", systemImage: "speaker.wave.2") }
                .padding(.vertical, 3)
            Divider()
            HStack {
                Label("Arrêt auto", systemImage: "timer")
                Spacer()
                Picker("Arrêt automatique", selection: $recorder.limit) {
                    ForEach(CaptureRules.limits, id: \.self) { t in Text(CaptureRules.duration(t)).tag(t) }
                }.labelsHidden().pickerStyle(.menu)
            }
        }.labelStyle(.titleAndIcon).padding(.horizontal, 16).padding(.vertical, 12)
         .background(Palette.surface, in: RoundedRectangle(cornerRadius: 23))
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Mes vidéos").font(.title3.bold())
                Spacer()
                Text("\(recorder.clips.count)").foregroundStyle(Palette.muted).monospacedDigit()
            }
            if recorder.clips.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "film.stack").font(.title2).foregroundStyle(Palette.mint)
                    Text("Ta première vidéo apparaîtra ici. Le micro et la caméra restent coupés.")
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(recorder.clips) { clip in
                HStack(spacing: 12) {
                    Button { preview = clip.url } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.title)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(clip.created, format: .dateTime.day().month(.abbreviated).hour().minute().second())
                                    .font(.subheadline.bold()).foregroundStyle(.white)
                                Text(clip.bytes).font(.caption).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    ShareLink(item: clip.url) { Image(systemName: "square.and.arrow.up").frame(width: 38, height: 44) }
                        .accessibilityLabel("Partager la vidéo")
                    Menu {
                        Button("Supprimer", role: .destructive) { toDelete = clip }
                    } label: { Image(systemName: "ellipsis").frame(width: 39, height: 44) }
                    .accessibilityLabel("Options de la vidéo")
                }.padding(10).background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
            }
            Button { showCommands = true } label: {
                Label("Raccourcis et TRIGGERcmd", systemImage: "bolt.horizontal.circle")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
            }
        }
    }
}
