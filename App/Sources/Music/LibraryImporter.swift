import Foundation
import AVFoundation
import SwiftData
import UniformTypeIdentifiers

enum LibraryImporter {
    static let audioTypes: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff,
                                       UTType(filenameExtension: "flac") ?? .audio,
                                       UTType(filenameExtension: "m4a") ?? .audio]

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "alac", "caf"]

    /// Copies picked files into the app and creates Track entries.
    @MainActor
    static func importFiles(_ urls: [URL], into context: ModelContext) async -> Int {
        var count = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let dest = copyIntoLibrary(url) else { continue }
            let track = await makeTrack(for: dest)
            context.insert(track)
            count += 1
        }
        try? context.save()
        return count
    }

    /// Adds files the user dropped into the app's Documents folder via the Files app.
    @MainActor
    static func scanDocuments(into context: ModelContext) async -> Int {
        let known = Set((try? context.fetch(FetchDescriptor<Track>()))?.map(\.fileName) ?? [])
        let fm = FileManager.default
        var count = 0
        // Move loose audio files from Documents root into Music/
        if let loose = try? fm.contentsOfDirectory(at: URL.documentsDirectory, includingPropertiesForKeys: nil) {
            for file in loose where audioExtensions.contains(file.pathExtension.lowercased()) {
                _ = copyIntoLibrary(file, move: true)
            }
        }
        guard let files = try? fm.contentsOfDirectory(at: MusicStorage.folder, includingPropertiesForKeys: nil) else { return 0 }
        for file in files where audioExtensions.contains(file.pathExtension.lowercased()) && !known.contains(file.lastPathComponent) {
            context.insert(await makeTrack(for: file))
            count += 1
        }
        try? context.save()
        return count
    }

    private static func copyIntoLibrary(_ url: URL, move: Bool = false) -> URL? {
        let fm = FileManager.default
        var dest = MusicStorage.folder.appendingPathComponent(url.lastPathComponent)
        if url.standardizedFileURL == dest.standardizedFileURL { return dest }
        if fm.fileExists(atPath: dest.path) {
            let base = url.deletingPathExtension().lastPathComponent
            dest = MusicStorage.folder.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(6)).\(url.pathExtension)")
        }
        do {
            if move { try fm.moveItem(at: url, to: dest) } else { try fm.copyItem(at: url, to: dest) }
            return dest
        } catch {
            return nil
        }
    }

    private static func makeTrack(for url: URL) async -> Track {
        let asset = AVURLAsset(url: url)
        var title = url.deletingPathExtension().lastPathComponent
        var artist = "Artista desconocido"
        var album = "Álbum desconocido"
        var artwork: Data?
        var duration: Double = 0

        if let d = try? await asset.load(.duration) { duration = d.seconds.isFinite ? d.seconds : 0 }
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { title = v }
                case .commonKeyArtist:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { artist = v }
                case .commonKeyAlbumName:
                    if let v = try? await item.load(.stringValue), !v.isEmpty { album = v }
                case .commonKeyArtwork:
                    artwork = try? await item.load(.dataValue)
                default: break
                }
            }
        }
        return Track(title: title, artist: artist, album: album, duration: duration,
                     fileName: url.lastPathComponent, artwork: artwork)
    }
}
