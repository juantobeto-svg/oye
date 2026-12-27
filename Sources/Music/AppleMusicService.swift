import Foundation
import MediaPlayer

/// Controla la app Música con MediaPlayer, que no exige cuenta de desarrollador de pago.
/// El catálogo se busca con la API pública de iTunes.
@MainActor
final class AppleMusicService {
    private struct SearchResponse: Decodable { let results: [Item] }

    private struct Item: Decodable {
        let trackId: Int?
        let collectionId: Int?
        let trackName: String?
        let collectionName: String?
        let artistName: String?
    }

    private var player: MPMusicPlayerController { MPMusicPlayerController.systemMusicPlayer }

    var isPlaying: Bool {
        MPMediaLibrary.authorizationStatus() == .authorized && player.playbackState == .playing
    }

    var nowPlaying: String? {
        guard MPMediaLibrary.authorizationStatus() == .authorized,
              let item = player.nowPlayingItem else { return nil }
        return Self.describe(item.title, item.artist)
    }

    func play(_ query: String, kind: MusicItemKind) async throws -> String {
        try await authorize()
        let description: String
        switch kind {
        case .song:
            let song = try await findSong(query)
            player.setQueue(with: [song.id])
            description = song.description
        case .album:
            guard let album = try await search(query, entity: "album", limit: 1).first,
                  let id = album.collectionId else { throw AppError("No encontré el álbum \(query).") }
            player.setQueue(with: [String(id)])
            description = Self.describe(album.collectionName, album.artistName)
        case .artist:
            let songs = try await search(query, entity: "song", attribute: "artistTerm", limit: 25)
            guard !songs.isEmpty else { throw AppError("No encontré al artista \(query).") }
            player.setQueue(with: songs.compactMap(\.trackId).map { String($0) })
            description = songs[0].artistName ?? query
        case .playlist:
            guard let playlist = playlist(named: query) else { throw missing(query) }
            guard playlist.count > 0 else { throw AppError("La playlist \(query) está vacía.") }
            player.setQueue(with: playlist)
            description = playlist.name ?? query
        }
        try await start()
        return description
    }

    func control(_ action: String) throws -> String {
        switch action {
        case "pause": player.pause()
        case "resume": player.play()
        case "next": player.skipToNextItem()
        case "previous": player.skipToPreviousItem()
        default: throw AppError("Acción no válida.")
        }
        return "Hecho."
    }

    func playlistNames() async throws -> [String] {
        try await authorize()
        return playlists().compactMap(\.name)
    }

    /// Añade la canción buscada, o la que suena si `query` es nil.
    func add(query: String?, to name: String, createIfMissing: Bool) async throws -> String {
        try await authorize()

        let song: (id: String, description: String)
        if let query {
            song = try await findSong(query)
        } else {
            guard let item = player.nowPlayingItem else {
                throw AppError("No suena nada en Apple Music.")
            }
            // "0" o vacío: archivo propio, sin equivalente en el catálogo.
            guard !item.playbackStoreID.isEmpty, item.playbackStoreID != "0" else {
                throw AppError("La canción que suena no es del catálogo de Apple Music.")
            }
            song = (item.playbackStoreID, Self.describe(item.title, item.artist))
        }

        let target: MPMediaPlaylist
        if let existing = playlist(named: name) {
            target = existing
        } else if createIfMissing {
            target = try await MPMediaLibrary.default().getPlaylist(
                with: UUID(), creationMetadata: MPMediaPlaylistCreationMetadata(name: name))
        } else {
            throw missing(name)
        }
        try await target.addItem(withProductID: song.id)
        return song.description
    }

    // MARK: - Privado

    private func start() async throws {
        player.play()
        // El reproductor del sistema no informa de errores: se comprueba si arrancó.
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(250))
            if player.playbackState == .playing { return }
        }
        throw AppError("Apple Music no empezó a sonar. Comprueba la suscripción y la conexión.")
    }

    private func playlists() -> [MPMediaPlaylist] {
        (MPMediaQuery.playlists().collections ?? []).compactMap { $0 as? MPMediaPlaylist }
    }

    private func playlist(named name: String) -> MPMediaPlaylist? {
        playlists().first { $0.name?.matches(name) == true }
    }

    private func missing(_ name: String) -> AppError {
        AppError("No existe la playlist \(name) en Apple Music.")
    }

    private func findSong(_ query: String) async throws -> (id: String, description: String) {
        guard let song = try await search(query, entity: "song", limit: 1).first,
              let id = song.trackId else { throw AppError("No encontré la canción \(query).") }
        return (String(id), Self.describe(song.trackName, song.artistName))
    }

    private func search(
        _ term: String, entity: String, attribute: String? = nil, limit: Int
    ) async throws -> [Item] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        if let attribute { components.queryItems!.append(URLQueryItem(name: "attribute", value: attribute)) }
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AppError("La búsqueda de Apple Music falló.")
        }
        return try JSONDecoder().decode(SearchResponse.self, from: data).results
    }

    private func authorize() async throws {
        guard await Self.requestPermission() else {
            throw AppError("Activa Apple Music para Oye en los ajustes del iPhone.")
        }
    }

    private nonisolated static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private static func describe(_ title: String?, _ artist: String?) -> String {
        [title, artist].compactMap { $0 }.joined(separator: ", de ")
    }
}
