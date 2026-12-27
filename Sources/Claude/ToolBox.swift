import EventKit
import Foundation
import UIKit
import UserNotifications

/// Acciones que Claude puede hacer en el iPhone.
@MainActor
final class ToolBox {
    private let appleMusic = AppleMusicService()
    private let youTube: YouTubeMusicService
    private let eventStore = EKEventStore()

    /// Enlace que saca al usuario de la app. Se abre cuando Claude termina de hablar.
    private(set) var pendingURL: URL?
    /// Con música sonando no conviene volver a abrir el micrófono, porque la cortaría.
    var isMusicPlaying: Bool { appleMusic.isPlaying }

    init(youTube: YouTubeMusicService) { self.youTube = youTube }

    func beginTurn() { pendingURL = nil }

    /// Ejecuta un bloque `tool_use` y devuelve su `tool_result`.
    func run(_ block: JSONObject) async -> JSONObject {
        var result: JSONObject = ["type": "tool_result", "tool_use_id": block["id"] as? String ?? ""]
        do {
            let name = block["name"] as? String ?? ""
            result["content"] = try await execute(name, input: block["input"] as? JSONObject ?? [:])
        } catch {
            result["content"] = error.localizedDescription
            result["is_error"] = true
        }
        return result
    }

    private func execute(_ name: String, input: JSONObject) async throws -> String {
        switch name {
        case "play_music": return try await playMusic(input)
        case "control_music": return try appleMusic.control(try string("action", in: input))
        case "now_playing": return nowPlaying()
        case "list_playlists": return try await listPlaylists(input)
        case "add_to_playlist": return try await addToPlaylist(input)
        case "create_reminder": return try await createReminder(input)
        case "set_timer": return try await setTimer(input)
        case "open": return try open(input)
        case "list_shortcuts":
            let names = Settings.shortcutNames
            return names.isEmpty ? "El usuario no ha añadido atajos en Ajustes." : names.joined(separator: "\n")
        case "run_shortcut": return try runShortcut(input)
        default: throw AppError("Herramienta desconocida: \(name)")
        }
    }

    // MARK: - Música

    private func service(_ input: JSONObject) -> MusicServiceKind {
        MusicServiceKind(rawValue: input["service"] as? String ?? "") ?? Settings.musicService
    }

    private func playMusic(_ input: JSONObject) async throws -> String {
        let query = try string("query", in: input)
        let kind = MusicItemKind(rawValue: input["kind"] as? String ?? "") ?? .song
        switch service(input) {
        case .appleMusic:
            let description = try await appleMusic.play(query, kind: kind)
            return "Sonando en Apple Music: \(description)"
        case .youTubeMusic:
            let (url, description) = try await youTube.link(for: query, kind: kind)
            pendingURL = url
            return "YouTube Music se abrirá al terminar tu respuesta con: \(description)"
        }
    }

    private func nowPlaying() -> String {
        var lines: [String] = []
        if let song = appleMusic.nowPlaying { lines.append("Apple Music: \(song)") }
        if let song = youTube.lastVideo?.title {
            lines.append("Última canción abierta en YouTube Music desde esta app: \(song)")
        }
        return lines.isEmpty ? "No detecto ninguna canción." : lines.joined(separator: "\n")
    }

    private func listPlaylists(_ input: JSONObject) async throws -> String {
        let names: [String]
        switch service(input) {
        case .appleMusic: names = try await appleMusic.playlistNames()
        case .youTubeMusic: names = try await youTube.playlists().map(\.title)
        }
        return names.isEmpty ? "No hay playlists." : names.joined(separator: "\n")
    }

    private func addToPlaylist(_ input: JSONObject) async throws -> String {
        let playlist = try string("playlist", in: input)
        let query = (input["query"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let create = input["create_if_missing"] as? Bool ?? false
        let song: String
        switch service(input) {
        case .appleMusic:
            song = try await appleMusic.add(query: query, to: playlist, createIfMissing: create)
        case .youTubeMusic:
            song = try await youTube.add(query: query, to: playlist, createIfMissing: create)
        }
        return "Añadida a \(playlist): \(song)"
    }

    // MARK: - Recordatorios y temporizadores

    private func createReminder(_ input: JSONObject) async throws -> String {
        let title = try string("title", in: input)
        guard try await eventStore.requestFullAccessToReminders() else {
            throw AppError("Falta el permiso de Recordatorios en los ajustes del iPhone.")
        }
        guard let calendar = eventStore.defaultCalendarForNewReminders() else {
            throw AppError("No hay ninguna lista de recordatorios.")
        }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title
        reminder.calendar = calendar
        if let text = input["due"] as? String, !text.isEmpty {
            guard let date = ISO8601DateFormatter().date(from: text) else {
                throw AppError("Fecha no válida. Usa ISO 8601 con zona horaria, sin fracciones de segundo.")
            }
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: date)
            reminder.addAlarm(EKAlarm(absoluteDate: date))
        }
        try eventStore.save(reminder, commit: true)
        return "Recordatorio creado: \(title)"
    }

    private func setTimer(_ input: JSONObject) async throws -> String {
        guard let seconds = (input["seconds"] as? NSNumber)?.doubleValue, seconds >= 1 else {
            throw AppError("Falta una duración válida en segundos.")
        }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw AppError("Falta el permiso de notificaciones en los ajustes del iPhone.")
        }
        let content = UNMutableNotificationContent()
        content.title = "Temporizador"
        content.body = input["label"] as? String ?? "Se acabó el tiempo."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        try await center.add(UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: trigger))
        return "Aviso programado en \(Int(seconds)) segundos. Suena como una notificación, no como una alarma."
    }

    // MARK: - Abrir otras apps

    private func open(_ input: JSONObject) throws -> String {
        let target = try string("target", in: input)
        var components = URLComponents()
        switch try string("kind", in: input) {
        case "call":
            components.scheme = "tel"
            components.path = try phoneNumber(target)
        case "message":
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&+=?#")
            let text = (input["text"] as? String ?? "")
                .addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            pendingURL = URL(string: "sms:\(try phoneNumber(target))&body=\(text)")
            return "Mensajes se abrirá con el borrador. El usuario debe pulsar enviar."
        case "directions":
            components = URLComponents(string: "https://maps.apple.com/")!
            components.queryItems = [URLQueryItem(name: "daddr", value: target)]
        case "website":
            guard let parsed = URLComponents(string: target), parsed.scheme == "https", parsed.host != nil else {
                throw AppError("Solo se pueden abrir direcciones https completas.")
            }
            components = parsed
        default:
            throw AppError("Tipo no válido.")
        }
        guard let url = components.url else { throw AppError("No pude crear el enlace.") }
        pendingURL = url
        return "Se abrirá al terminar tu respuesta."
    }

    private func phoneNumber(_ text: String) throws -> String {
        let digits = text.filter { "+0123456789".contains($0) }
        guard digits.count >= 3 else { throw AppError("Hace falta un número de teléfono.") }
        return digits
    }

    private func runShortcut(_ input: JSONObject) throws -> String {
        let requested = try string("name", in: input)
        // Solo los atajos que el usuario autorizó en Ajustes.
        guard let name = Settings.shortcutNames.first(where: { $0.matches(requested) }) else {
            throw AppError("Ese atajo no está en la lista de Ajustes.")
        }
        var components = URLComponents(string: "shortcuts://run-shortcut")!
        components.queryItems = [URLQueryItem(name: "name", value: name)]
        if let text = input["text"] as? String, !text.isEmpty {
            components.queryItems! += [
                URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: text)
            ]
        }
        pendingURL = components.url
        return "El atajo \(name) se ejecutará al terminar tu respuesta."
    }

    private func string(_ key: String, in input: JSONObject) throws -> String {
        guard let value = input[key] as? String, !value.isEmpty else {
            throw AppError("Falta el campo \(key).")
        }
        return value
    }

    // MARK: - Definiciones para la API

    static let definitions: [JSONObject] = makeDefinitions()

    private static func makeDefinitions() -> [JSONObject] {
        let service = choice(
            ["default", "apple_music", "youtube_music"],
            "Servicio de música. default es el que el usuario eligió en Ajustes.")
        return [
            tool("play_music", "Busca y reproduce música.", [
                "service": service,
                "query": text("Título y artista, nombre del álbum, del artista o de la playlist."),
                "kind": choice(
                    MusicItemKind.allCases.map(\.rawValue),
                    "playlist se refiere a las playlists del propio usuario.")
            ], required: ["service", "query", "kind"]),
            tool("control_music", "Controla la reproducción de Apple Music. No funciona con YouTube Music.", [
                "action": choice(["pause", "resume", "next", "previous"], "Qué hacer.")
            ], required: ["action"]),
            tool("now_playing", "Dice qué canción suena en Apple Music y la última que esta app abrió en YouTube Music."),
            tool("list_playlists", "Lista las playlists del usuario.", ["service": service], required: ["service"]),
            tool("add_to_playlist", "Añade una canción a una playlist del usuario.", [
                "service": service,
                "playlist": text("Nombre de la playlist."),
                "query": text("Título y artista. Omítelo para guardar la canción actual."),
                "create_if_missing": [
                    "type": "boolean",
                    "description": "Crea la playlist si no existe. Actívalo solo si el usuario lo pide."
                ]
            ], required: ["service", "playlist"]),
            tool("create_reminder", "Crea un recordatorio en la app Recordatorios.", [
                "title": text("Qué recordar."),
                "due": text("Fecha y hora en ISO 8601 con zona horaria, por ejemplo 2027-01-15T18:00:00+01:00.")
            ], required: ["title"]),
            tool("set_timer", "Programa un aviso para dentro de un tiempo.", [
                "seconds": ["type": "integer", "description": "Duración en segundos."],
                "label": text("Texto del aviso.")
            ], required: ["seconds"]),
            tool("open", "Prepara una llamada, un borrador de mensaje, una ruta en Mapas o una página web.", [
                "kind": choice(["call", "message", "directions", "website"], "Qué abrir."),
                "target": text("Número de teléfono, destino o dirección https."),
                "text": text("Texto del mensaje, solo para message.")
            ], required: ["kind", "target"]),
            tool("list_shortcuts", "Lista los atajos de la app Atajos que el usuario permite usar."),
            tool("run_shortcut", "Ejecuta un atajo permitido.", [
                "name": text("Nombre exacto del atajo."),
                "text": text("Texto de entrada opcional.")
            ], required: ["name"]),
            [
                "type": "web_search_20260318", "name": "web_search", "max_uses": 3,
                "allowed_callers": ["direct"]
            ]
        ]
    }

    private static func choice(_ values: [String], _ description: String) -> JSONObject {
        ["type": "string", "enum": values, "description": description]
    }

    private static func text(_ description: String) -> JSONObject {
        ["type": "string", "description": description]
    }

    private static func tool(
        _ name: String, _ description: String, _ properties: JSONObject = [:], required: [String] = []
    ) -> JSONObject {
        let schema: JSONObject = [
            "type": "object", "properties": properties, "required": required, "additionalProperties": false
        ]
        return ["name": name, "description": description, "input_schema": schema]
    }
}
