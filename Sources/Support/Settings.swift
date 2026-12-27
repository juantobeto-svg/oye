import Foundation
import Security

enum MusicServiceKind: String, CaseIterable, Identifiable {
    case appleMusic = "apple_music"
    case youTubeMusic = "youtube_music"

    var id: String { rawValue }
    var title: String { self == .appleMusic ? "Apple Music" : "YouTube Music" }
}

enum MusicItemKind: String, CaseIterable {
    case song, album, artist, playlist
}

/// Preferencias no secretas. Las claves coinciden con los @AppStorage de SettingsView.
enum Settings {
    struct Option: Identifiable {
        let id: String
        let title: String
    }

    static let models = [
        Option(id: "claude-opus-5-6", title: "Opus 5.6 (el más capaz)"),
        Option(id: "claude-sonnet-5-6", title: "Sonnet 5.6 (más barato)"),
        Option(id: "claude-haiku-5-5", title: "Haiku 5.5 (el más barato)")
    ]
    static let languages = [
        Option(id: "es-ES", title: "Español (España)"),
        Option(id: "es-MX", title: "Español (México)"),
        Option(id: "es-US", title: "Español (EE. UU.)"),
        Option(id: "en-US", title: "Inglés (EE. UU.)")
    ]

    private static var defaults: UserDefaults { .standard }

    static var model: String { defaults.string(forKey: "model") ?? models[0].id }
    static var language: String { defaults.string(forKey: "language") ?? defaultLanguage }
    static var musicService: MusicServiceKind {
        MusicServiceKind(rawValue: defaults.string(forKey: "musicService") ?? "") ?? .appleMusic
    }
    static var googleClientID: String {
        (defaults.string(forKey: "googleClientID") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var shortcutNames: [String] {
        (defaults.string(forKey: "shortcuts") ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static var defaultLanguage: String {
        let region = Locale.current.region?.identifier ?? "ES"
        return languages.first { $0.id == "es-\(region)" }?.id ?? (region == "ES" ? "es-ES" : "es-MX")
    }
}

/// Secretos guardados en el llavero, solo en este dispositivo.
enum Keychain {
    enum Item: String {
        case claudeKey = "claude-api-key"
        case googleRefreshToken = "google-refresh-token"
    }

    private static func baseQuery(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Oye", kSecAttrAccount: item.rawValue]
    }

    static func read(_ item: Item) -> String? {
        var query = baseQuery(item)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Guarda el valor, o lo borra si es nil o está vacío.
    @discardableResult
    static func write(_ value: String?, to item: Item) -> Bool {
        SecItemDelete(baseQuery(item) as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var query = baseQuery(item)
        query[kSecValueData] = Data(value.utf8)
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}

extension String {
    /// Compara nombres sin distinguir mayúsculas, acentos ni espacios sobrantes.
    func matches(_ other: String) -> Bool {
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return normalized(self) == normalized(other)
    }
}
