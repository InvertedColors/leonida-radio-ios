import Foundation
import Observation

@MainActor
@Observable
final class RadioLibraryStore {
    private(set) var stations: [RadioStation] = []
    private(set) var shows: [RadioShow] = []
    private(set) var trackTitles: [String: TrackTitle] = [:]
    private(set) var djTrackCues: [DJTrackCue] = []
    private(set) var shared = SharedPools(ad: [], news: [])
    private(set) var rules: RadioRules?
    private(set) var rootURL: URL?
    private(set) var isImporting = false
    private(set) var importMessage: String?
    private(set) var statusMessage: String?
    var errorMessage: String?

    private let fileManager = FileManager.default

    init() {
        let url = documentsURL.appendingPathComponent("RadioLibrary", isDirectory: true)
        if fileManager.fileExists(atPath: url.appendingPathComponent("stations.json").path) {
            do {
                try loadLibrary(at: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    var hasLibrary: Bool { rootURL != nil }

    func importLibrary(from sourceURL: URL) async {
        guard !isImporting else { return }
        isImporting = true
        importMessage = "Copying the radio library to this iPhone. The library is about 5 GB, so the first copy can take a while."
        defer {
            isImporting = false
            importMessage = nil
        }

        do {
            let destination = documentsURL.appendingPathComponent("RadioLibrary", isDirectory: true)
            var staging = documentsURL.appendingPathComponent("RadioLibrary-importing", isDirectory: true)
            let backup = documentsURL.appendingPathComponent("RadioLibrary-backup", isDirectory: true)
            try removeIfPresent(staging)
            try removeIfPresent(backup)

            try await copyFolder(sourceURL, to: staging)
            try validateLibrary(at: staging)
            var backupValues = URLResourceValues()
            backupValues.isExcludedFromBackup = true
            try staging.setResourceValues(backupValues)

            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.moveItem(at: destination, to: backup)
            }
            do {
                try fileManager.moveItem(at: staging, to: destination)
                try removeIfPresent(backup)
            } catch {
                if fileManager.fileExists(atPath: backup.path) {
                    try? fileManager.moveItem(at: backup, to: destination)
                }
                throw error
            }
            try loadLibrary(at: destination)
        } catch {
            do {
                try removeIfPresent(documentsURL.appendingPathComponent("RadioLibrary-importing", isDirectory: true))
                errorMessage = "Could not import the radio library: \(error.localizedDescription)"
            } catch let cleanupError {
                errorMessage = "Could not import the radio library: \(error.localizedDescription). Temporary files could not be removed: \(cleanupError.localizedDescription)"
            }
        }
    }

    func audioURL(for relativePath: String) throws -> URL {
        guard let rootURL else {
            throw LibraryError.notImported
        }
        guard !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/").contains("..") else {
            throw LibraryError.invalidAudioPath(relativePath)
        }
        let url = rootURL.appendingPathComponent(relativePath).standardizedFileURL
        guard url.path.hasPrefix(rootURL.standardizedFileURL.path + "/") else {
            throw LibraryError.invalidAudioPath(relativePath)
        }
        return url
    }

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private func copyFolder(_ sourceURL: URL, to destinationURL: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let hasScope = sourceURL.startAccessingSecurityScopedResource()
                defer {
                    if hasScope {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }

                do {
                    let manager = FileManager.default
                    try manager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
                    guard let enumerator = manager.enumerator(
                        at: sourceURL,
                        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                        options: [.skipsHiddenFiles]
                    ) else {
                        throw LibraryError.cannotReadFolder
                    }

                    for case let fileURL as URL in enumerator {
                        let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        guard values.isSymbolicLink != true else { continue }
                        let relativePath = fileURL.path.replacingOccurrences(of: sourceURL.path + "/", with: "")
                        guard !relativePath.isEmpty,
                              !relativePath.split(separator: "/").contains("..") else { continue }
                        let destination = destinationURL.appendingPathComponent(relativePath)
                        if values.isDirectory == true {
                            try manager.createDirectory(at: destination, withIntermediateDirectories: true)
                        } else {
                            try manager.createDirectory(
                                at: destination.deletingLastPathComponent(),
                                withIntermediateDirectories: true
                            )
                            try manager.copyItem(at: fileURL, to: destination)
                        }
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func validateLibrary(at url: URL) throws {
        let manifestURL = url.appendingPathComponent("stations.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(RadioLibrary.self, from: data)
        guard !manifest.stations.isEmpty else {
            throw LibraryError.noStations
        }
        let firstAudio = manifest.stations
            .flatMap(\.songs)
            .first(where: { fileManager.fileExists(atPath: url.appendingPathComponent($0.file).path) })
        guard firstAudio != nil else {
            throw LibraryError.noPlayableAudio
        }
    }

    private func loadLibrary(at url: URL) throws {
        try validateLibrary(at: url)
        let manifestData = try Data(contentsOf: url.appendingPathComponent("stations.json"))
        let manifest = try JSONDecoder().decode(RadioLibrary.self, from: manifestData)
        let names = try bundledJSON([String: String].self, named: "station_names")
        let stationInfo = try bundledJSON(StationInfoCatalog.self, named: "station_info")
        let radioRules = try bundledJSON(RadioRules.self, named: "radio_rules")
        let djTrackCues = try bundledJSON([DJTrackCue].self, named: "dj_track_cues")
        let titlesURL = url.appendingPathComponent("track_titles.json")
        let titles: [String: TrackTitle] = fileManager.fileExists(atPath: titlesURL.path)
            ? try JSONDecoder().decode([String: TrackTitle].self, from: Data(contentsOf: titlesURL))
            : [:]
        let podcastsURL = url.appendingPathComponent("podcasts.json")
        let podcastCatalog: PodcastCatalog = fileManager.fileExists(atPath: podcastsURL.path)
            ? try JSONDecoder().decode(PodcastCatalog.self, from: Data(contentsOf: podcastsURL))
            : PodcastCatalog(shows: [])

        stations = manifest.stations.enumerated().map { index, original in
            var station = original
            station.index = index
            station.name = names[station.slug]?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty ?? original.name
            station.genre = stationInfo.stations[station.slug]?.genre
            station.hosts = stationInfo.stations[station.slug]?.hosts ?? []
            return station
        }
        trackTitles = titles
        self.djTrackCues = djTrackCues
        shows = podcastCatalog.shows
        shared = manifest.shared
        rules = radioRules
        rootURL = url
        let episodeCount = podcastCatalog.shows.reduce(0) { count, show in
            count + show.episodes.filter { $0.file != nil && $0.duration != nil }.count
        }
        statusMessage = "\(stations.count) stations · \(episodeCount) episodes · \(manifest.shared.ad.count) adverts"
    }

    private func bundledJSON<T: Decodable>(_ type: T.Type, named name: String) throws -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw LibraryError.missingBundledMetadata(name)
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func removeIfPresent(_ url: URL) throws {
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private enum LibraryError: LocalizedError {
    case notImported
    case invalidAudioPath(String)
    case cannotReadFolder
    case noStations
    case noPlayableAudio
    case missingBundledMetadata(String)

    var errorDescription: String? {
        switch self {
        case .notImported:
            return "Import the extracted radio library first."
        case .invalidAudioPath(let path):
            return "The library contains an invalid audio path: \(path)"
        case .cannotReadFolder:
            return "The selected folder could not be opened."
        case .noStations:
            return "The selected folder does not contain any stations."
        case .noPlayableAudio:
            return "No playable station audio was found. Choose the extracted library folder."
        case .missingBundledMetadata(let file):
            return "The app is missing its bundled \(file).json metadata."
        }
    }
}
