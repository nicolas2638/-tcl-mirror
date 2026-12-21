import SwiftUI
import UIKit

struct Commands: View {
    @ObservedObject var remote: Remote
    @Environment(\.dismiss) private var dismiss
    @State private var reveal = false
    @State private var rotate = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section("Sur l’iPhone") {
                    Label("Dis à Siri « Enregistre mon écran avec Capture Nico ».", systemImage: "waveform")
                    Label("Dans Raccourcis, choisis « Demander un enregistrement ». Tu peux l’associer au bouton Action.", systemImage: "bolt.circle")
                    Button {
                        UIPasteboard.general.string = CaptureRules.requestURL
                        copied = true
                    } label: {
                        Label(copied ? "Lien copié" : "Copier le lien de demande", systemImage: "link")
                    }
                    Text(CaptureRules.requestURL).font(.footnote.monospaced()).foregroundStyle(.secondary)
                }
                Section {
                    Text("Active l’écoute seulement pour recevoir une demande. L’iPhone et le PC doivent utiliser le même réseau local. Garde cette app ouverte ou reviens-y après la demande.")
                        .font(.subheadline)
                    HStack {
                        Text("Adresse Wi-Fi")
                        Spacer()
                        Text(remote.address.isEmpty ? "Indisponible" : remote.address).monospacedDigit()
                        Button { remote.refreshAddress() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).accessibilityLabel("Actualiser l’adresse")
                    }
                    DisclosureGroup("Associer mon PC", isExpanded: $reveal) {
                        Text("Saisis cette clé dans le programme Windows sur ton PC personnel. Garde-la privée.").font(.footnote)
                        Text(stride(from: 0, to: remote.key.count, by: 4).map {
                            String(remote.key.dropFirst($0).prefix(4))
                        }.joined(separator: " ")).font(.system(.body, design: .monospaced).bold())
                        Button("Changer la clé", role: .destructive) { rotate = true }
                    }
                    if let end = remote.deadline {
                        HStack {
                            Text("Temps restant")
                            Spacer()
                            Text(timerInterval: Date()...max(end, Date().addingTimeInterval(0.1)), countsDown: true)
                                .monospacedDigit().frame(width: 86)
                        }
                        Button("Fermer l’écoute", role: .destructive) { remote.close() }
                    } else {
                        Button {
                            reveal = false
                            remote.arm()
                            if remote.deadline != nil { dismiss() }
                        } label: {
                            Label("Écouter le PC pendant 2 min", systemImage: "wifi")
                        }
                    }
                    if !remote.message.isEmpty { Text(remote.message).foregroundStyle(.secondary) }
                } header: {
                    Text("TRIGGERcmd · facultatif")
                } footer: {
                    Text("Le PC peut demander une capture. Il n’obtient ni le contrôle du téléphone, ni la vidéo. L’écoute se ferme après deux minutes.")
                }

                Section("Confidentialité") {
                    Text("Le sélecteur d’iOS demande ton accord. Les notifications peuvent apparaître dans la vidéo. Active Ne pas déranger si besoin.")
                    Text("Les MP4 sont conservés dans Fichiers › Sur mon iPhone › Capture Nico › Captures. Exporte tes vidéos avant de désinstaller l’app.")
                }.font(.subheadline)
            }.navigationTitle("Commandes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .onAppear { remote.refreshAddress() }
            .alert("Remplacer la clé ?", isPresented: $rotate) {
                Button("Annuler", role: .cancel) {}
                Button("Remplacer", role: .destructive) { remote.rotate() }
            } message: { Text("Il faudra associer le PC à nouveau.") }
        }
    }
}
