import AppIntents
import SwiftUI

@main
struct OyeApp: App {
    var body: some Scene {
        WindowGroup { ContentView(assistant: .shared, listener: Assistant.shared.listener) }
    }
}

/// Acción que aparece en la app Atajos. Atajos vocales la lanza con "Oye Claude".
struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Hablar con Claude"
    static let description = IntentDescription("Abre Oye y empieza a escuchar.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Assistant.shared.startListening()
        return .result()
    }
}

struct OyeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkIntent(),
            phrases: ["Hablar con \(.applicationName)", "Abre \(.applicationName)"],
            shortTitle: "Hablar con Claude",
            systemImageName: "waveform"
        )
    }
}
