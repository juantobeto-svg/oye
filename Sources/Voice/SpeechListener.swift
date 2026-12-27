import AVFoundation
import Speech

/// Escucha una frase y devuelve el texto cuando la persona deja de hablar.
@MainActor
final class SpeechListener: ObservableObject {
    @Published private(set) var transcript = ""

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Task<Void, Never>?
    private var continuation: CheckedContinuation<String, Never>?

    /// Devuelve una cadena vacía si nadie habla.
    func listen(language: String) async throws -> String {
        stop()
        transcript = ""

        guard await Self.requestSpeechPermission(), await AVAudioApplication.requestRecordPermission() else {
            throw AppError("Activa Micrófono y Reconocimiento de voz para Oye en los ajustes del iPhone.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable else {
            throw AppError("El reconocimiento de voz no está disponible ahora.")
        }
        try Task.checkCancellation()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        let input = engine.inputNode
        guard input.outputFormat(forBus: 0).sampleRate > 0 else {
            throw AppError("No hay ningún micrófono disponible.")
        }
        self.request = request
        Self.installTap(on: input, feeding: request)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            task = Self.startTask(recognizer, request) { [weak self] text, isFinal, failed in
                Task { @MainActor in
                    // Ignora avisos tardíos de una escucha anterior.
                    guard let self, self.request === request else { return }
                    self.handle(text: text, isFinal: isFinal, failed: failed)
                }
            }
            finish(after: 7)
        }
    }

    /// Termina de escuchar y entrega lo que se haya oído.
    func stop() {
        silenceTimer?.cancel()
        silenceTimer = nil
        if let request {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            request.endAudio()
        }
        request = nil
        task?.cancel()
        task = nil
        continuation?.resume(returning: transcript)
        continuation = nil
    }

    private func handle(text: String?, isFinal: Bool, failed: Bool) {
        if let text, !text.isEmpty, text != transcript {
            transcript = text
            finish(after: 1.4)
        }
        if isFinal || failed { stop() }
    }

    private func finish(after seconds: Double) {
        silenceTimer?.cancel()
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    // El sistema llama a estos bloques desde otros hilos, por eso se crean
    // en funciones nonisolated y no heredan el hilo principal.

    private nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func installTap(
        on node: AVAudioInputNode, feeding request: SFSpeechAudioBufferRecognitionRequest
    ) {
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated static func startTask(
        _ recognizer: SFSpeechRecognizer,
        _ request: SFSpeechAudioBufferRecognitionRequest,
        onUpdate: @escaping @Sendable (String?, Bool, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onUpdate(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
        }
    }
}
