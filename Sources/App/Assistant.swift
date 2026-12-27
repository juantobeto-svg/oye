import SwiftUI
import UIKit

/// Coordina el ciclo: escuchar, pensar, hablar y volver a escuchar.
@MainActor
final class Assistant: ObservableObject {
    static let shared = Assistant()

    enum Phase { case idle, listening, thinking, speaking }

    struct Line: Identifiable {
        enum Role { case user, claude, error }
        let id = UUID()
        let role: Role
        let text: String
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var lines: [Line] = []

    let listener = SpeechListener()
    let youTube: YouTubeMusicService
    private let speaker = Speaker()
    private let claude = ClaudeClient()
    private let tools: ToolBox
    private var session: Task<Void, Never>?

    private init() {
        let youTube = YouTubeMusicService()
        self.youTube = youTube
        tools = ToolBox(youTube: youTube)
    }

    /// Empieza una conversación por voz. La usan el botón y "Oye Claude".
    func startListening() { start(with: nil) }

    func send(_ text: String) { start(with: text) }

    func stop() {
        session?.cancel()
        session = nil
        listener.stop()
        speaker.stop()
        speaker.releaseAudio()
        phase = .idle
    }

    func clear() {
        stop()
        claude.reset()
        lines = []
    }

    private func start(with text: String?) {
        stop()
        session = Task {
            do {
                try await converse(startingWith: text)
            } catch {
                if !Task.isCancelled { lines.append(Line(role: .error, text: error.localizedDescription)) }
            }
            // Si se canceló, otra sesión puede estar usando ya el audio.
            guard !Task.isCancelled else { return }
            speaker.releaseAudio()
            phase = .idle
        }
    }

    private func converse(startingWith text: String?) async throws {
        guard let apiKey = Keychain.read(.claudeKey) else {
            throw AppError("Añade tu clave de API de Claude en Ajustes.")
        }
        var typed = text
        while true {
            let question: String
            if let typed {
                question = typed
            } else {
                phase = .listening
                question = try await listener.listen(language: Settings.language)
            }
            try Task.checkCancellation()
            guard !question.isEmpty else { return }
            lines.append(Line(role: .user, text: question))

            phase = .thinking
            speaker.releaseAudio()
            tools.beginTurn()
            let answer = try await claude.send(question, apiKey: apiKey, model: Settings.model, tools: tools)
            try Task.checkCancellation()
            lines.append(Line(role: .claude, text: answer))

            phase = .speaking
            await speaker.speak(answer, language: Settings.language)
            try Task.checkCancellation()

            if let url = tools.pendingURL {
                speaker.releaseAudio()
                if await !UIApplication.shared.open(url) {
                    throw AppError("No pude abrir la otra app.")
                }
                return
            }
            // Con música sonando, el micrófono la cortaría; escrito, no hace falta voz.
            if tools.isMusicPlaying || typed != nil { return }
            typed = nil
        }
    }
}
