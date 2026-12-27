import SwiftUI

struct SettingsView: View {
    @ObservedObject var youTube: YouTubeMusicService
    @Environment(\.dismiss) private var dismiss

    @AppStorage("model") private var model = Settings.models[0].id
    @AppStorage("language") private var language = Settings.defaultLanguage
    @AppStorage("musicService") private var musicService = MusicServiceKind.appleMusic.rawValue
    @AppStorage("googleClientID") private var googleClientID = ""
    @AppStorage("shortcuts") private var shortcuts = ""

    @State private var apiKey = Keychain.read(.claudeKey) ?? ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Clave de API (sk-ant-…)", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Modelo", selection: $model) {
                        ForEach(Settings.models) { Text($0.title).tag($0.id) }
                    }
                } header: {
                    Text("Claude")
                } footer: {
                    Text("La clave se guarda en el llavero de este iPhone y solo se envía a Anthropic.")
                }

                Section("Voz") {
                    Picker("Idioma", selection: $language) {
                        ForEach(Settings.languages) { Text($0.title).tag($0.id) }
                    }
                }

                Section {
                    Picker("Servicio predeterminado", selection: $musicService) {
                        ForEach(MusicServiceKind.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    if youTube.isConnected {
                        Button("Desconectar YouTube Music", role: .destructive) { youTube.disconnect() }
                    } else {
                        TextField("ID de cliente de Google", text: $googleClientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Conectar YouTube Music", action: connect)
                            .disabled(googleClientID.isEmpty)
                    }
                } header: {
                    Text("Música")
                }

                Section {
                    TextEditor(text: $shortcuts)
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Atajos permitidos")
                } header: {
                    Text("Atajos permitidos")
                } footer: {
                    Text("Escribe un nombre por línea, igual que en la app Atajos. Claude solo podrá ejecutar estos.")
                }
            }
            .navigationTitle("Ajustes")
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo", action: save) }
            }
            .alert("Algo falló", isPresented: .constant(errorMessage != nil)) {
                Button("Aceptar") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if Keychain.write(key, to: .claudeKey) {
            dismiss()
        } else {
            errorMessage = "No pude guardar la clave en el llavero."
        }
    }

    private func connect() {
        Task {
            do { try await youTube.connect() } catch { errorMessage = error.localizedDescription }
        }
    }
}
