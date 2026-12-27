import SwiftUI

struct ContentView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var listener: SpeechListener
    @State private var draft = ""
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                conversation
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 40)
                    .padding(.horizontal)
                micButton
                textField
            }
            .navigationTitle("Oye")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Borrar conversación", systemImage: "trash") { assistant.clear() }
                        .disabled(assistant.lines.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Ajustes", systemImage: "gearshape") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(youTube: assistant.youTube) }
        }
        .onAppear { showSettings = Keychain.read(.claudeKey) == nil }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(assistant.lines) { line in
                        Text(line.text)
                            .foregroundStyle(line.role == .error ? .red : .primary)
                            .textSelection(.enabled)
                            .padding(12)
                            .background(
                                line.role == .user ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground),
                                in: .rect(cornerRadius: 16))
                            .frame(maxWidth: .infinity, alignment: line.role == .user ? .trailing : .leading)
                            .id(line.id)
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: assistant.lines.count) {
                withAnimation { proxy.scrollTo(assistant.lines.last?.id, anchor: .bottom) }
            }
        }
    }

    private var status: String {
        switch assistant.phase {
        case .idle: "Toca para hablar"
        case .listening: listener.transcript.isEmpty ? "Te escucho…" : listener.transcript
        case .thinking: "Pensando…"
        case .speaking: "Toca para interrumpir"
        }
    }

    private var micButton: some View {
        Button {
            switch assistant.phase {
            case .idle, .speaking: assistant.startListening()
            case .listening, .thinking: assistant.stop()
            }
        } label: {
            Image(systemName: assistant.phase == .idle ? "mic.fill" : "waveform")
                .font(.system(size: 34))
                .symbolEffect(.variableColor.iterative, isActive: assistant.phase != .idle)
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(Color.accentColor, in: .circle)
        }
        .accessibilityLabel(assistant.phase == .idle ? "Hablar" : status)
    }

    private var textField: some View {
        HStack {
            TextField("O escribe aquí", text: $draft)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .onSubmit(submit)
            Button("Enviar", systemImage: "arrow.up.circle.fill", action: submit)
                .labelStyle(.iconOnly)
                .font(.title2)
                .disabled(draft.isEmpty)
        }
        .padding([.horizontal, .bottom])
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        assistant.send(text)
    }
}
