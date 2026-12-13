import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor
@Observable
final class RadioPlaybackModel {
    static var savedWeatherPreset: RadioWeatherPreset {
        RadioWeatherPreset(rawValue: UserDefaults.standard.string(forKey: "radio.weatherPreset") ?? "")
            ?? .sunny
    }

    private(set) var currentStation: RadioStation?
    private(set) var currentItem: RadioProgramItem?
    private(set) var isPlaying = false
    private(set) var elapsed = 0.0
    private(set) var duration = 0.0
    private(set) var isVoiceOverMixActive = false
    private(set) var voiceOverMixUnavailable = false
    var errorMessage: String?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var scheduler: RadioScheduler?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var currentHeadroom = 0.0
    @ObservationIgnored private var isCurrentItemMixed = false
    @ObservationIgnored private var isPreparingPlayback = false
    @ObservationIgnored private var playbackPreparationToken = UUID()
    @ObservationIgnored private var lastPodcastPositionSave = 0.0
    @ObservationIgnored private var isRestoringPodcastPosition = false
    @ObservationIgnored private var noDJOverSong = UserDefaults.standard.bool(forKey: "radio.noDJOverSong")
    @ObservationIgnored private var podcastRestoreToken = UUID()
    @ObservationIgnored private var libraryStore: RadioLibraryStore?
    @ObservationIgnored private var demandQueue: [RadioProgramItem] = []
    @ObservationIgnored private var history: [RadioProgramItem] = []
    @ObservationIgnored private var historyPosition = -1
    @ObservationIgnored private var wasAirPlayOutputActive = false
    @ObservationIgnored private var hasShownAirPlayMixNotice = false
    @ObservationIgnored private var airPlayNoticeItemID: UUID?

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        wasAirPlayOutputActive = isAirPlayOutputActive
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let seconds = time.seconds.isFinite ? time.seconds : nil else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.isRestoringPodcastPosition {
                    self.elapsed = max(0, seconds)
                }
                if !self.isPreparingPlayback {
                    self.isPlaying = self.player.timeControlStatus == .playing
                }
                self.savePodcastPosition()
                self.updateNowPlayingTime()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self,
                      let finishedItem = notification.object as? AVPlayerItem,
                      finishedItem === self.player.currentItem else { return }
                self.handleCurrentItemEnded()
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleAudioRouteChange() }
        }
    }

    func tune(to station: RadioStation, using library: RadioLibraryStore) {
        guard let rules = library.rules else {
            errorMessage = "Radio schedule metadata could not be loaded."
            return
        }
        savePodcastPosition(force: true)
        cancelPendingPlaybackPreparation()
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservation?.invalidate()
        currentStation = station
        currentItem = nil
        demandQueue = []
        history = []
        historyPosition = -1
        elapsed = 0
        duration = 0
        errorMessage = nil
        libraryStore = library
        scheduler = RadioScheduler(
            station: station,
            shared: library.shared,
            titles: library.trackTitles,
            shows: library.shows,
            djTrackCues: library.djTrackCues,
            weatherPreset: Self.savedWeatherPreset,
            noDJOverSong: noDJOverSong,
            rules: rules
        )
        playNext()
    }

    func playOnDemand(show: RadioShow, episode: RadioEpisode, using library: RadioLibraryStore) {
        guard let file = episode.file, let duration = episode.duration else {
            errorMessage = "This episode is not available in the imported library."
            return
        }
        savePodcastPosition(force: true)
        cancelPendingPlaybackPreparation()
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservation?.invalidate()
        currentStation = nil
        currentItem = nil
        scheduler = nil
        libraryStore = library
        history = []
        historyPosition = -1
        demandQueue = [
            RadioProgramItem(
                file: file,
                title: episode.title,
                detail: "\(show.name) · \(show.host)",
                category: "Podcast",
                duration: duration,
                headroom: nil
            )
        ]
        elapsed = 0
        self.duration = 0
        errorMessage = nil
        playNext()
    }

    func togglePlayback() {
        if isPlaying {
            player.pause()
            isPlaying = false
            savePodcastPosition(force: true)
            updateNowPlayingTime()
        } else if player.currentItem != nil {
            player.play()
            isPlaying = true
            updateNowPlayingTime()
        } else {
            playNext()
        }
    }

    func skip() {
        playNext()
    }

    func playPrevious() {
        guard historyPosition >= 0 else { return }
        if historyPosition == 0 {
            seek(to: 0)
            return
        }
        savePodcastPosition(force: true)
        historyPosition -= 1
        play(history[historyPosition])
    }

    func setWeatherPreset(_ preset: RadioWeatherPreset) {
        scheduler?.setWeatherPreset(preset)
    }

    func setNoDJOverSong(_ disabled: Bool) {
        guard noDJOverSong != disabled else { return }
        noDJOverSong = disabled
        UserDefaults.standard.set(disabled, forKey: "radio.noDJOverSong")
        scheduler?.setNoDJOverSong(disabled)
        guard disabled, let item = currentItem, !item.voiceOvers.isEmpty else { return }
        play(withoutVoiceOvers(item), startingAt: elapsed, shouldResume: isPlaying)
    }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), duration)
        isRestoringPodcastPosition = false
        podcastRestoreToken = UUID()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        elapsed = target
        savePodcastPosition(force: true)
        updateNowPlayingTime()
    }

    private func playNext() {
        guard let libraryStore else { return }
        savePodcastPosition(force: true)
        cancelPendingPlaybackPreparation()
        if scheduler == nil {
            if historyPosition + 1 < history.count {
                historyPosition += 1
                play(history[historyPosition])
                return
            }
            guard !demandQueue.isEmpty else {
                isPlaying = false
                updateNowPlayingTime()
                return
            }
            let item = demandQueue.removeFirst()
            appendToHistory(item)
            play(item)
            return
        }
        guard currentStation != nil else { return }
        if historyPosition + 1 < history.count {
            historyPosition += 1
            play(history[historyPosition])
            return
        }
        for _ in 0..<25 {
            guard var engine = scheduler, let item = engine.next() else {
                errorMessage = "This station does not have any playable audio."
                return
            }
            scheduler = engine
            do {
                try validateAudio(item, using: libraryStore)
                appendToHistory(item)
                play(item)
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        player.pause()
        isPlaying = false
        errorMessage = "No playable audio was found in the next 25 scheduled items."
    }

    private func validateAudio(_ item: RadioProgramItem, using library: RadioLibraryStore) throws {
        let url = try library.audioURL(for: item.file)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    private func appendToHistory(_ item: RadioProgramItem) {
        if historyPosition + 1 < history.count {
            history.removeSubrange((historyPosition + 1)..<history.count)
        }
        history.append(item)
        historyPosition = history.count - 1
    }

    private func play(
        _ item: RadioProgramItem,
        startingAt startPosition: Double = 0,
        shouldResume: Bool = true
    ) {
        guard let libraryStore else { return }
        let item = noDJOverSong ? withoutVoiceOvers(item) : item
        do {
            isRestoringPodcastPosition = false
            podcastRestoreToken = UUID()
            if currentItem?.file != item.file {
                savePodcastPosition(force: true)
            }
            let url = try libraryStore.audioURL(for: item.file)
            let preparationToken = UUID()
            playbackPreparationToken = preparationToken
            isPreparingPlayback = true
            player.pause()
            player.replaceCurrentItem(with: nil)
            currentItem = item
            currentHeadroom = item.headroom ?? 0
            isCurrentItemMixed = false
            isVoiceOverMixActive = false
            updateAirPlayMixNotice(for: item)
            duration = item.duration
            elapsed = min(max(startPosition, 0), item.duration)
            isPlaying = shouldResume
            updateNowPlayingInfo()
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let playerItem = try await self.makePlayerItem(
                        for: item,
                        sourceURL: url,
                        using: libraryStore
                    )
                    guard self.playbackPreparationToken == preparationToken else { return }
                    self.itemObservation?.invalidate()
                    self.itemObservation = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
                        guard observed.status == .failed else { return }
                        let reason = observed.error?.localizedDescription ?? "The audio format could not be played."
                        Task { @MainActor [weak self] in
                            guard let self, self.player.currentItem === playerItem else { return }
                            if self.isAirPlayOutputActive, playerItem.audioMix != nil {
                                self.play(item, startingAt: self.elapsed, shouldResume: self.isPlaying)
                            } else {
                                self.errorMessage = "Could not play \(item.file): \(reason)"
                            }
                        }
                    }
                    self.isCurrentItemMixed = playerItem.audioMix != nil
                    self.isVoiceOverMixActive = self.isCurrentItemMixed && !item.voiceOvers.isEmpty
                    self.updateAirPlayMixNotice(for: item)
                    self.player.replaceCurrentItem(with: playerItem)
                    self.updateHeadroomGain()
                    var shouldPlayImmediately = self.isPlaying
                    if startPosition > 0 {
                        self.isPreparingPlayback = true
                        shouldPlayImmediately = false
                        let resumeToken = preparationToken
                        self.player.seek(
                            to: CMTime(seconds: startPosition, preferredTimescale: 600),
                            toleranceBefore: .zero,
                            toleranceAfter: .zero
                        ) { [weak self] _ in
                            Task { @MainActor [weak self] in
                                guard let self,
                                      self.playbackPreparationToken == resumeToken,
                                      self.currentItem?.id == item.id else { return }
                                self.isPreparingPlayback = false
                                self.elapsed = min(max(startPosition, 0), item.duration)
                                if self.isPlaying {
                                    self.player.play()
                                }
                                self.updateNowPlayingTime()
                            }
                        }
                    } else {
                        self.isPreparingPlayback = false
                    }
                    if item.category == "Podcast" {
                        let key = self.podcastPositionKey(for: item.file)
                        let savedPosition = UserDefaults.standard.double(forKey: key)
                        if savedPosition >= item.duration - 2 {
                            UserDefaults.standard.removeObject(forKey: key)
                        } else if savedPosition > 0 {
                            let restoreToken = UUID()
                            self.podcastRestoreToken = restoreToken
                            self.isRestoringPodcastPosition = true
                            self.elapsed = savedPosition
                            self.player.seek(
                                to: CMTime(seconds: savedPosition, preferredTimescale: 600),
                                toleranceBefore: .zero,
                                toleranceAfter: .zero
                            ) { [weak self] _ in
                                Task { @MainActor [weak self] in
                                    guard let self,
                                          self.podcastRestoreToken == restoreToken,
                                          self.currentItem?.file == item.file else { return }
                                    self.elapsed = savedPosition
                                    self.isRestoringPodcastPosition = false
                                }
                            }
                        }
                    }
                    if shouldPlayImmediately && self.isPlaying {
                        self.player.play()
                    }
                    self.updateNowPlayingInfo()
                } catch {
                    guard self.playbackPreparationToken == preparationToken else { return }
                    self.isPreparingPlayback = false
                    self.isPlaying = false
                    self.errorMessage = "Could not prepare \(item.file): \(error.localizedDescription)"
                }
            }
        } catch {
            isPlaying = false
            errorMessage = error.localizedDescription
        }
    }

    private func withoutVoiceOvers(_ item: RadioProgramItem) -> RadioProgramItem {
        var item = item
        item.voiceOvers = []
        return item
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            errorMessage = "Could not enable background audio: \(error.localizedDescription)"
        }
    }

    private func configureRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skip() }
            return .success
        }
        commands.previousTrackCommand.isEnabled = true
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.playPrevious() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor [weak self] in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func pause() {
        player.pause()
        isPlaying = false
        savePodcastPosition(force: true)
        updateNowPlayingTime()
    }

    private func resume() {
        guard player.currentItem != nil else { return }
        player.play()
        isPlaying = true
        updateNowPlayingTime()
    }

    private func updateHeadroomGain() {
        let gain = pow(10, -currentHeadroom / 2000)
        player.volume = isCurrentItemMixed ? 1 : Float(min(1, max(0, gain)))
    }

    private func makePlayerItem(
        for item: RadioProgramItem,
        sourceURL: URL,
        using library: RadioLibraryStore
    ) async throws -> AVPlayerItem {
        guard !item.voiceOvers.isEmpty, !isAirPlayOutputActive else {
            return AVPlayerItem(url: sourceURL)
        }
        do {
            let mixedPlayerItem = try await makeMixedPlayerItem(for: item, sourceURL: sourceURL, using: library)
            return isAirPlayOutputActive ? AVPlayerItem(url: sourceURL) : mixedPlayerItem
        } catch {
            errorMessage = "Could not mix a DJ voice-over for \(item.title); playing the original track. \(error.localizedDescription)"
            return AVPlayerItem(url: sourceURL)
        }
    }

    private func makeMixedPlayerItem(
        for item: RadioProgramItem,
        sourceURL: URL,
        using library: RadioLibraryStore
    ) async throws -> AVPlayerItem {
        let songAsset = AVURLAsset(url: sourceURL)
        let songTracks = try await songAsset.loadTracks(withMediaType: .audio)
        guard let songTrack = songTracks.first else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: sourceURL])
        }
        let songTrackTimeRange = try await songTrack.load(.timeRange)
        let assetDuration = try await songAsset.load(.duration).seconds
        let songDuration = min(item.duration, assetDuration)
        guard songDuration.isFinite, songDuration > 0 else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: sourceURL])
        }

        let composition = AVMutableComposition()
        guard let musicTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let timelineDuration = CMTime(seconds: songDuration, preferredTimescale: 600)
        try musicTrack.insertTimeRange(
            CMTimeRange(start: songTrackTimeRange.start, duration: timelineDuration),
            of: songTrack,
            at: .zero
        )

        let baseGain = Float(min(1, max(0, pow(10, -(item.headroom ?? 0) / 2000))))
        let musicParameters = AVMutableAudioMixInputParameters(track: musicTrack)
        musicParameters.setVolume(baseGain, at: .zero)
        var inputParameters: [AVAudioMixInputParameters] = [musicParameters]
        var insertedVoiceOverCount = 0

        for voiceOver in item.voiceOvers {
            let start = max(0, voiceOver.start)
            let end = min(songDuration, voiceOver.end)
            guard end > start else { continue }
            let voiceURL = try library.audioURL(for: voiceOver.file)
            guard FileManager.default.fileExists(atPath: voiceURL.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: voiceURL.path])
            }
            let voiceAsset = AVURLAsset(url: voiceURL)
            let voiceTracks = try await voiceAsset.loadTracks(withMediaType: .audio)
            guard let voiceTrack = voiceTracks.first else {
                throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: voiceURL])
            }
            let voiceTrackTimeRange = try await voiceTrack.load(.timeRange)
            let voiceAssetDuration = try await voiceAsset.load(.duration).seconds
            let voiceDuration = min(end - start, voiceAssetDuration)
            guard voiceDuration.isFinite, voiceDuration > 0,
                  let compositionVoiceTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: voiceURL])
            }
            try compositionVoiceTrack.insertTimeRange(
                CMTimeRange(
                    start: voiceTrackTimeRange.start,
                    duration: CMTime(seconds: voiceDuration, preferredTimescale: 600)
                ),
                of: voiceTrack,
                at: CMTime(seconds: start, preferredTimescale: 600)
            )

            let voiceGain = Float(min(1, max(0, pow(10, -(voiceOver.headroom ?? 0) / 2000))))
            let voiceParameters = AVMutableAudioMixInputParameters(track: compositionVoiceTrack)
            voiceParameters.setVolume(voiceGain, at: .zero)
            inputParameters.append(voiceParameters)

            let duckedGain = baseGain * 0.32
            let rampDuration = 0.12
            let rampStart = max(0, start - rampDuration)
            let rampInDuration = start - rampStart
            if rampInDuration > 0 {
                musicParameters.setVolumeRamp(
                    fromStartVolume: baseGain,
                    toEndVolume: duckedGain,
                    timeRange: CMTimeRange(
                        start: CMTime(seconds: rampStart, preferredTimescale: 600),
                        duration: CMTime(seconds: rampInDuration, preferredTimescale: 600)
                    )
                )
            }
            musicParameters.setVolume(duckedGain, at: CMTime(seconds: start, preferredTimescale: 600))
            let rampOutDuration = min(rampDuration, max(0, songDuration - (start + voiceDuration)))
            if rampOutDuration > 0 {
                musicParameters.setVolumeRamp(
                    fromStartVolume: duckedGain,
                    toEndVolume: baseGain,
                    timeRange: CMTimeRange(
                        start: CMTime(seconds: start + voiceDuration, preferredTimescale: 600),
                        duration: CMTime(seconds: rampOutDuration, preferredTimescale: 600)
                    )
                )
            }
            insertedVoiceOverCount += 1
        }

        let playerItem = AVPlayerItem(asset: composition)
        if insertedVoiceOverCount > 0 {
            let audioMix = AVMutableAudioMix()
            audioMix.inputParameters = inputParameters
            playerItem.audioMix = audioMix
        }
        return playerItem
    }

    private func cancelPendingPlaybackPreparation() {
        playbackPreparationToken = UUID()
        isPreparingPlayback = false
    }

    private var isAirPlayOutputActive: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            $0.portType == .airPlay
        }
    }

    private func handleAudioRouteChange() {
        let isAirPlay = isAirPlayOutputActive
        if isAirPlay && !wasAirPlayOutputActive {
            hasShownAirPlayMixNotice = false
            airPlayNoticeItemID = nil
        } else if !isAirPlay {
            hasShownAirPlayMixNotice = false
            airPlayNoticeItemID = nil
        }
        wasAirPlayOutputActive = isAirPlay
        updateAirPlayMixNotice(for: currentItem)

        guard let item = currentItem, !item.voiceOvers.isEmpty else {
            isVoiceOverMixActive = false
            return
        }
        if isAirPlay {
            guard player.currentItem?.audioMix != nil else { return }
        } else {
            guard player.currentItem?.audioMix == nil else { return }
        }
        play(item, startingAt: elapsed, shouldResume: isPlaying)
    }

    private func updateAirPlayMixNotice(for item: RadioProgramItem?) {
        guard isAirPlayOutputActive, let item else {
            voiceOverMixUnavailable = false
            airPlayNoticeItemID = nil
            return
        }
        if airPlayNoticeItemID == item.id {
            voiceOverMixUnavailable = true
            return
        }
        guard !hasShownAirPlayMixNotice else {
            voiceOverMixUnavailable = false
            airPlayNoticeItemID = nil
            return
        }
        hasShownAirPlayMixNotice = true
        airPlayNoticeItemID = item.id
        voiceOverMixUnavailable = true
    }

    private func handleCurrentItemEnded() {
        if currentItem?.category == "Podcast", let file = currentItem?.file {
            UserDefaults.standard.removeObject(forKey: podcastPositionKey(for: file))
        }
        playNext()
    }

    private func savePodcastPosition(force: Bool = false) {
        guard !isRestoringPodcastPosition,
              !isPreparingPlayback,
              let item = currentItem,
              item.category == "Podcast",
              duration > 0 else { return }
        let now = Date.timeIntervalSinceReferenceDate
        guard force || now - lastPodcastPositionSave >= 5 else { return }
        lastPodcastPositionSave = now
        let key = podcastPositionKey(for: item.file)
        if elapsed < 1 {
            UserDefaults.standard.removeObject(forKey: key)
        } else if elapsed >= duration - 2 {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(elapsed, forKey: key)
        }
    }

    private func podcastPositionKey(for file: String) -> String {
        "radio.podcastPosition.\(file)"
    }

    private func updateNowPlayingInfo() {
        guard let item = currentItem else { return }
        let title = item.category == "Station ident"
            ? currentStation?.name.uppercased() ?? item.title.uppercased()
            : item.title
        let parts = title.components(separatedBy: " — ")
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: parts.first ?? item.title,
            MPMediaItemPropertyAlbumTitle: currentStation?.name ?? item.detail,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPMediaItemPropertyPlaybackDuration: duration
        ]
        if item.category != "Station ident" {
            if parts.count > 1 {
                info[MPMediaItemPropertyArtist] = parts.dropFirst().joined(separator: " — ")
            } else {
                info[MPMediaItemPropertyArtist] = item.category
            }
        }
        if let image = nowPlayingArtwork() {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func nowPlayingArtwork() -> UIImage? {
        if let station = currentStation,
           let rootURL = libraryStore?.rootURL {
            let logoURL = rootURL
                .appendingPathComponent("logos/\(station.slug).png")
                .standardizedFileURL
            if let image = UIImage(contentsOfFile: logoURL.path) {
                return image
            }
        }
        return UIImage(named: "RadioAppArtwork")
    }

    private func updateNowPlayingTime() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
