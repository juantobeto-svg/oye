import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// YouTube Music no tiene API propia. Se usa la de YouTube para buscar y editar
/// playlists (las cuentas comparten playlists) y enlaces para abrir la app.
@MainActor
final class YouTubeMusicService: NSObject, ObservableObject {
    struct Playlist { let id: String; let title: String }
    struct Video { let id: String; let title: String }

    @Published private(set) var isConnected = Keychain.read(.googleRefreshToken) != nil
    private(set) var lastVideo: Video?

    private var accessToken: (value: String, expires: Date)?
    private var authSession: ASWebAuthenticationSession?

    // MARK: - Reproducir y guardar

    func link(for query: String, kind: MusicItemKind) async throws -> (URL, String) {
        if kind == .playlist {
            let playlist = try await requirePlaylist(named: query)
            let items = try await call("playlistItems", [
                "part": "contentDetails", "playlistId": playlist.id, "maxResults": "1"
            ])
            guard let first = (items["items"] as? [JSONObject])?.first,
                  let id = (first["contentDetails"] as? JSONObject)?["videoId"] as? String else {
                throw AppError("La playlist \(playlist.title) está vacía.")
            }
            return (Self.musicURL("watch", ["v": id, "list": playlist.id]), playlist.title)
        }
        // Sin cuenta conectada, o para álbumes y artistas, se abre la búsqueda.
        guard isConnected, kind == .song else {
            return (Self.musicURL("search", ["q": query]),
                    "resultados de \(query); el usuario debe tocar el que quiera")
        }
        let video = try await findVideo(query)
        lastVideo = video
        return (Self.musicURL("watch", ["v": video.id]), video.title)
    }

    /// Añade la canción buscada, o la última abierta desde esta app si `query` es nil.
    func add(query: String?, to name: String, createIfMissing: Bool) async throws -> String {
        let video: Video
        if let query {
            video = try await findVideo(query)
        } else if let lastVideo {
            video = lastVideo
        } else {
            throw AppError("iOS no permite saber qué suena en YouTube Music. Pide al usuario el nombre de la canción.")
        }

        let playlistID: String
        if let existing = try await playlists().first(where: { $0.title.matches(name) }) {
            playlistID = existing.id
        } else if createIfMissing {
            let created = try await call("playlists", ["part": "snippet,status"], body: [
                "snippet": ["title": name], "status": ["privacyStatus": "private"]
            ])
            guard let id = created["id"] as? String else { throw AppError("No pude crear la playlist.") }
            playlistID = id
        } else {
            throw missing(name)
        }

        _ = try await call("playlistItems", ["part": "snippet"], body: [
            "snippet": [
                "playlistId": playlistID,
                "resourceId": ["kind": "youtube#video", "videoId": video.id]
            ] as JSONObject
        ])
        return video.title
    }

    func playlists() async throws -> [Playlist] {
        var result: [Playlist] = []
        var page: String?
        repeat {
            var query = ["part": "snippet", "mine": "true", "maxResults": "50"]
            query["pageToken"] = page
            let json = try await call("playlists", query)
            for item in json["items"] as? [JSONObject] ?? [] {
                if let id = item["id"] as? String,
                   let title = (item["snippet"] as? JSONObject)?["title"] as? String {
                    result.append(Playlist(id: id, title: title))
                }
            }
            page = json["nextPageToken"] as? String
        } while page != nil
        return result
    }

    private func requirePlaylist(named name: String) async throws -> Playlist {
        guard let playlist = try await playlists().first(where: { $0.title.matches(name) }) else {
            throw missing(name)
        }
        return playlist
    }

    private func missing(_ name: String) -> AppError {
        AppError("No existe la playlist \(name) en YouTube Music.")
    }

    private func findVideo(_ query: String) async throws -> Video {
        let json = try await call("search", [
            "part": "snippet", "type": "video", "videoCategoryId": "10", "maxResults": "1", "q": query
        ])
        guard let item = (json["items"] as? [JSONObject])?.first,
              let id = (item["id"] as? JSONObject)?["videoId"] as? String else {
            throw AppError("No encontré \(query) en YouTube Music.")
        }
        let snippet = item["snippet"] as? JSONObject
        let title = [snippet?["title"], snippet?["channelTitle"]]
            .compactMap { $0 as? String }.joined(separator: ", de ")
        return Video(id: id, title: title)
    }

    private static func musicURL(_ path: String, _ query: [String: String]) -> URL {
        url("https://music.youtube.com/\(path)", query)
    }

    private static func url(_ base: String, _ query: [String: String]) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.url!
    }

    // MARK: - API

    private func call(
        _ path: String, _ query: [String: String], body: JSONObject? = nil
    ) async throws -> JSONObject {
        let token = try await validToken()
        var request = URLRequest(url: Self.url("https://www.googleapis.com/youtube/v3/\(path)", query))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject ?? [:]
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            let detail = (json["error"] as? JSONObject)?["message"] as? String ?? "sin detalles"
            throw AppError("YouTube respondió con un error: \(detail)")
        }
        return json
    }

    // MARK: - Inicio de sesión con Google (OAuth con PKCE)

    func connect() async throws {
        let clientID = Settings.googleClientID
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix) else {
            throw AppError("Pega un ID de cliente de Google que termine en \(suffix).")
        }
        let scheme = "com.googleusercontent.apps." + clientID.dropLast(suffix.count)
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.randomToken()
        let state = Self.randomToken()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        let authURL = Self.url("https://accounts.google.com/o/oauth2/v2/auth", [
            "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
            "scope": "https://www.googleapis.com/auth/youtube",
            "code_challenge": challenge, "code_challenge_method": "S256", "state": state
        ])
        let callback = try await authenticate(authURL, scheme: scheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw AppError("Google no completó el inicio de sesión.")
        }

        let json = try await requestToken([
            "client_id": clientID, "code": code, "code_verifier": verifier,
            "redirect_uri": redirect, "grant_type": "authorization_code"
        ])
        guard let refresh = json["refresh_token"] as? String,
              Keychain.write(refresh, to: .googleRefreshToken) else {
            throw AppError("No pude guardar la sesión de Google.")
        }
        isConnected = true
    }

    func disconnect() {
        Keychain.write(nil, to: .googleRefreshToken)
        accessToken = nil
        isConnected = false
    }

    private func validToken() async throws -> String {
        if let accessToken, accessToken.expires > Date() { return accessToken.value }
        guard let refresh = Keychain.read(.googleRefreshToken) else {
            throw AppError("Falta conectar YouTube Music en los ajustes de Oye.")
        }
        let json = try await requestToken([
            "client_id": Settings.googleClientID, "refresh_token": refresh, "grant_type": "refresh_token"
        ])
        guard let token = json["access_token"] as? String else {
            throw AppError("Google no devolvió un acceso válido.")
        }
        return token
    }

    private func requestToken(_ fields: [String: String]) async throws -> JSONObject {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").utf8)

        let (data, _) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject ?? [:]
        if json["error"] as? String == "invalid_grant" {
            disconnect()
            throw AppError("La sesión de Google caducó. Vuelve a conectarla en los ajustes de Oye.")
        }
        guard let token = json["access_token"] as? String else {
            throw AppError("Google rechazó el acceso: \(json["error_description"] as? String ?? "sin detalles")")
        }
        let lifetime = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        accessToken = (token, Date().addingTimeInterval(lifetime - 60))
        return json
    }

    private func authenticate(_ url: URL, scheme: String) async throws -> URL {
        defer { authSession = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = Self.makeSession(url, scheme: scheme, continuation)
            session.presentationContextProvider = self
            authSession = session
            session.start()
        }
    }

    private static func makeSession(
        _ url: URL, scheme: String, _ continuation: CheckedContinuation<URL, Error>
    ) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
            if let callback {
                continuation.resume(returning: callback)
            } else {
                continuation.resume(throwing: error ?? AppError("Inicio de sesión cancelado."))
            }
        }
    }

    private static func randomToken() -> String {
        base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension YouTubeMusicService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor()
        }
    }
}
