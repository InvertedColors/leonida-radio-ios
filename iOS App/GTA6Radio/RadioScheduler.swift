import Foundation

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

private struct PendingRadioItem {
    let item: RadioProgramItem
    let category: String
    var preservesCategoryHistory = false
}

struct RadioScheduler {
#if DEBUG
    private static let debugShatteredDreamsTrackID = 1717
#endif

    private let station: RadioStation
    private let shared: SharedPools
    private let titles: [String: TrackTitle]
    private let shows: [RadioShow]
    private let djTrackCues: [DJTrackCue]
    private let rules: RadioRules
    private let startTime: Date
    private(set) var noDJOverSong: Bool
    private(set) var weatherPreset: RadioWeatherPreset
    private var random: SeededGenerator
    private var pools: [String: [RadioProgramItem]] = [:]
    private var positions: [String: Int] = [:]
    private var lastPlayed: [String: (time: Double, count: Int)] = [:]
    private var lastDJLine: [String: Double] = [:]
    private var pendingItems: [PendingRadioItem] = []
    private var pendingCueSongFiles: Set<String> = []
    private var pendingCategory: String?
    private var clock = 0.0
    private var previousCategory: String?
    private var runLength = 0
    private var count = 0
    private var nextMixAt: Double
    private var mixIndex = 0
    private var talkEpisodes: [RadioProgramItem] = []
    private var talkEpisodePosition = 0
    private var talkBreakDue = false
    private var talkAds: [RadioProgramItem] = []
#if DEBUG
    private var debugSongCount = 0
    private var debugTrackIDs: [Int] = []
#endif

    init(
        station: RadioStation,
        shared: SharedPools,
        titles: [String: TrackTitle],
        shows: [RadioShow],
        djTrackCues: [DJTrackCue],
        weatherPreset: RadioWeatherPreset,
        noDJOverSong: Bool,
        rules: RadioRules
    ) {
        self.station = station
        self.shared = shared
        self.titles = titles
        self.shows = shows
        self.djTrackCues = djTrackCues
        self.weatherPreset = weatherPreset
        self.noDJOverSong = noDJOverSong
        self.rules = rules
        startTime = Date()
        random = SeededGenerator(seed: UInt64(0x5eed + station.index * 7919))
        let first = rules.mixSchedule?.firstAfterMinutes ?? 40
        let every = (rules.mixSchedule?.everyHours ?? 3) * 3600
        nextMixAt = first * 60 + Double.random(in: 0..<every, using: &random)

        let songs = station.mode == "talk"
            ? station.songs.sorted {
                if $0.trackID != $1.trackID { return $0.trackID < $1.trackID }
                let left = UInt64($0.source.dropFirst(2), radix: 16) ?? 0
                let right = UInt64($1.source.dropFirst(2), radix: 16) ?? 0
                return left < right
            }
            : station.songs
        var sourcePools: [String: [RadioProgramItem]] = [
            "MUSIC": songs.map { song in
                let title = titles[String(song.trackID)] ?? titles["src:\(song.source)"]
                let fallback = station.mode == "talk" ? "Segment \(song.trackID)" : "Track \(song.trackID)"
                let name = title.map { "\($0.title) — \($0.artist)" } ?? fallback
                return RadioProgramItem(
                    file: song.file,
                    title: name,
                    detail: station.name,
                    category: station.mode == "talk" ? "Show segment" : "Now playing",
                    duration: song.duration,
                    headroom: song.headroom
                )
            }
        ]
        let clips = station.clips
        let mappedCueClips = Set(
            djTrackCues.filter { $0.station == station.slug }.map(\.clip)
        )
        sourcePools["IDENT"] = items(clips["ident"] ?? [], category: "Station ident")
        let weatherLines = (clips["dj_general"] ?? []).filter { clip in
            switch weatherPreset {
            case .sunny: clip.weather == "good"
            case .rainy: clip.weather == "bad"
            case .both: clip.weather == "good" || clip.weather == "bad"
            case .off: false
            }
        }
        sourcePools["DJ_BANTER"] = items(
            (clips["dj_general"] ?? []).filter {
                $0.weather == nil && $0.timeOfDay == nil && $0.duration > 6
                    && !mappedCueClips.contains($0.file)
            }
                + weatherLines.filter { $0.duration > 6 && !mappedCueClips.contains($0.file) },
            category: "DJ"
        )
        sourcePools["DJ_BANTER_STORY"] = items(clips["dj_solo"] ?? [], category: "DJ")
        sourcePools["ADVERT"] = (rules.noAdverts ?? []).contains(station.slug)
            ? []
            : items(shared.ad + (clips["station_ad"] ?? []), category: "Advert")
        sourcePools["TO_NEWS"] = items(clips["dj_to_news"] ?? [], category: "DJ · to the news")
        sourcePools["NEWS"] = (clips["dj_to_news"] ?? []).isEmpty
            ? []
            : items(shared.news, category: "Weasel News")
        sourcePools["WEATHER"] = items(clips["weather"] ?? [], category: "Weather")

        for (category, var items) in sourcePools {
            if station.mode != "talk" || category != "MUSIC" {
                items.shuffle(using: &random)
            }
            pools[category] = items
            positions[category] = 0
        }

        let stationShows = shows.filter { $0.slug == station.slug }
        let maxEpisodes = stationShows.map(\.episodes.count).max() ?? 0
        if maxEpisodes > 0 {
            for episodeIndex in 0..<maxEpisodes {
                for show in stationShows {
                    guard show.episodes.indices.contains(episodeIndex),
                          let file = show.episodes[episodeIndex].file,
                          let duration = show.episodes[episodeIndex].duration else { continue }
                    let episode = show.episodes[episodeIndex]
                    talkEpisodes.append(RadioProgramItem(
                        file: file,
                        title: episode.title,
                        detail: "\(show.name) · \(show.host)",
                        category: show.name,
                        duration: duration,
                        headroom: nil
                    ))
                }
            }
        }
        let ads = shared.ad + (station.clips["station_ad"] ?? [])
        talkAds = items(ads, category: "Advert")
        talkAds.shuffle(using: &random)
#if DEBUG
        if station.slug == "st_24b045000" {
            debugTrackIDs = makeDebugTrackIDs()
        }
#endif
    }

    mutating func setWeatherPreset(_ preset: RadioWeatherPreset) {
        guard weatherPreset != preset else { return }
        weatherPreset = preset
        let clips = station.clips["dj_general"] ?? []
        let weatherLines = clips.filter { clip in
            switch preset {
            case .sunny: clip.weather == "good"
            case .rainy: clip.weather == "bad"
            case .both: clip.weather == "good" || clip.weather == "bad"
            case .off: false
            }
        }
        let mappedCueClips = Set(
            djTrackCues.filter { $0.station == station.slug }.map(\.clip)
        )
        let general = clips.filter {
            $0.weather == nil && $0.timeOfDay == nil && $0.duration > 6
                && !mappedCueClips.contains($0.file)
        }
            + weatherLines.filter { $0.duration > 6 && !mappedCueClips.contains($0.file) }
        pools["DJ_BANTER"] = items(general, category: "DJ")
        positions["DJ_BANTER"] = 0
        pools["DJ_BANTER"]?.shuffle(using: &random)
    }

    mutating func setNoDJOverSong(_ disabled: Bool) {
        noDJOverSong = disabled
    }

    mutating func next() -> RadioProgramItem? {
        if !pendingItems.isEmpty {
            let pending = pendingItems.removeFirst()
            if station.mode != "talk", isMusic(pending.category) {
                return makeMusicItem(pending.item, category: pending.category)
            }
            if pending.preservesCategoryHistory {
                recordCue(pending.item, category: pending.category)
            } else {
                record(pending.item, category: pending.category)
            }
            return pending.item
        }

        if !station.mixes.isEmpty, clock >= nextMixAt {
            let mix = station.mixes[mixIndex % station.mixes.count]
            mixIndex += 1
            let parts = mix.parts.map { part in
                RadioProgramItem(
                    file: part.file,
                    title: mix.title,
                    detail: station.name,
                    category: "Scheduled mix",
                    duration: part.duration,
                    headroom: part.headroom
                )
            }
            pendingItems = parts.map { PendingRadioItem(item: $0, category: "MIX") }
            if let ident = nextFromPool("IDENT") {
                pendingItems.append(PendingRadioItem(item: ident, category: "IDENT"))
            }
            let every = (rules.mixSchedule?.everyHours ?? 3) * 3600
            nextMixAt += every
            return next()
        }

        if station.mode == "talk" {
            if talkBreakDue {
                talkBreakDue = false
                let adCount = 1 + Int.random(in: 0...1, using: &random)
                for _ in 0..<adCount {
                    if let ad = nextTalkAd() {
                        pendingItems.append(PendingRadioItem(item: ad, category: "ADVERT"))
                    }
                }
                if let ident = nextFromPool("IDENT") {
                    pendingItems.append(PendingRadioItem(item: ident, category: "IDENT"))
                }
                if !pendingItems.isEmpty {
                    let pending = pendingItems.removeFirst()
                    record(pending.item, category: pending.category)
                    return pending.item
                }
            }
            return nextTalkItem()
        }

        let category = pendingCategory ?? chooseCategory()
        pendingCategory = nil
        if category == "NEWS", let handoff = nextFromPool("TO_NEWS") {
            let news = nextFromPool("NEWS") ?? RadioProgramItem(
                file: handoff.file,
                title: handoff.title,
                detail: handoff.detail,
                category: "Weasel News",
                duration: handoff.duration,
                headroom: handoff.headroom
            )
            pendingItems.append(PendingRadioItem(item: news, category: "NEWS"))
            record(handoff, category: "TO_NEWS")
            return handoff
        }
        guard let item = isMusic(category) ? nextMusicItem() : nextFromPool(category) else { return nil }
        if category == "ADVERT", let cue = nextCommercialBreakCue(),
           let cueItem = cueProgramItem(for: cue) {
            pendingItems.insert(
                PendingRadioItem(item: item, category: category, preservesCategoryHistory: true),
                at: 0
            )
            recordCue(cueItem, category: "DJ_BANTER")
#if DEBUG
            print("[Vice City FM debug] Commercial break cue \(cue.clip)")
#endif
            return cueItem
        }
        if station.mode != "talk", isMusic(category) {
            return makeMusicItem(item, category: category)
        }
        record(item, category: category)
        return item
    }

    private mutating func makeMusicItem(_ item: RadioProgramItem, category: String) -> RadioProgramItem {
        guard let song = station.songs.first(where: { $0.file == item.file }) else {
            record(item, category: category)
            return item
        }
        if pendingCueSongFiles.remove(item.file) == nil,
           let cue = randomSongCue(for: song.trackID, before: true),
           let cueItem = cueProgramItem(for: cue) {
            pendingCueSongFiles.insert(item.file)
            pendingItems.insert(PendingRadioItem(item: item, category: category), at: 0)
            recordCue(cueItem, category: "DJ_BANTER")
#if DEBUG
            print("[Vice City FM debug] Cue \(cue.clip) before track \(song.trackID)")
#endif
            return cueItem
        }

        if let cue = randomSongCue(for: song.trackID, before: false),
           let cueItem = cueProgramItem(for: cue) {
            pendingItems.append(
                PendingRadioItem(item: cueItem, category: "DJ_BANTER", preservesCategoryHistory: true)
            )
#if DEBUG
            print("[Vice City FM debug] Cue \(cue.clip) after track \(song.trackID)")
#endif
        }

        let begin = clock
        var result = item
        var voiceOvers: [RadioVoiceOver] = []
        var shouldUseRandomVoiceOver = !noDJOverSong
#if DEBUG
        let debugLine = !noDJOverSong && station.slug == "st_24b045000" && debugSongCount < 5
            ? (debugSongCount.isMultiple(of: 2) ? "weather" : "dj")
            : nil
        let debugOverlay = debugLine.flatMap { debugVoiceOver(for: song, line: $0, begin: begin) }
        shouldUseRandomVoiceOver = !noDJOverSong && debugOverlay == nil
        if let debugOverlay {
            voiceOvers.append(debugOverlay)
            print("[Vice City FM debug] Song \(debugSongCount + 1): \(debugLine ?? "voice-over") overlay \(debugOverlay.kind) \(debugOverlay.file)")
        }
#endif
        if shouldUseRandomVoiceOver,
           Double.random(in: 0..<1, using: &random) < (rules.djIntroChance ?? 0.6),
           let intro = selectVoiceOver(
               lineType: "intro",
               window: song.intro,
               begin: begin,
               songDuration: song.duration,
               currentCategory: category,
               nextCategory: nil
           ) {
            voiceOvers.append(intro)
        }

        record(item, category: category)
        let mixDue = !station.mixes.isEmpty && clock >= nextMixAt
        let nextCategory = mixDue ? nil : chooseCategory()
        pendingCategory = nextCategory
        if shouldUseRandomVoiceOver,
           Double.random(in: 0..<1, using: &random) < (rules.djOutroChance ?? 0.4),
           let outro = selectVoiceOver(
               lineType: "outro",
               window: song.outro,
               begin: begin,
               songDuration: song.duration,
               currentCategory: category,
               nextCategory: nextCategory
           ) {
            voiceOvers.append(outro)
        }
        result.voiceOvers = voiceOvers.sorted { $0.start < $1.start }
#if DEBUG
        if station.slug == "st_24b045000" {
            debugSongCount += 1
        }
#endif
        return result
    }

    private mutating func nextMusicItem() -> RadioProgramItem? {
#if DEBUG
        if station.slug == "st_24b045000",
           debugTrackIDs.indices.contains(debugSongCount),
           let trackID = debugTrackIDs.dropFirst(debugSongCount).first,
           let item = pools["MUSIC"]?.first(where: { candidate in
               station.songs.first(where: { $0.file == candidate.file })?.trackID == trackID
           }) {
            positions["MUSIC", default: 0] += 1
            return item
        }
#endif
        return nextFromPool("MUSIC")
    }

    private func cueProgramItem(for cue: DJTrackCue) -> RadioProgramItem? {
        guard let clip = station.clips["dj_general"]?.first(where: { $0.file == cue.clip }) else {
            return nil
        }
        return RadioProgramItem(
            file: clip.file,
            title: "DJ",
            detail: URL(fileURLWithPath: clip.file).deletingPathExtension().lastPathComponent,
            category: "DJ",
            duration: clip.duration,
            headroom: clip.headroom
        )
    }

    private mutating func nextCommercialBreakCue() -> DJTrackCue? {
        let candidates = djTrackCues.filter {
            $0.station == station.slug && $0.beforeCommercials == true
        }
        guard !candidates.isEmpty else { return nil }
        return candidates[Int.random(in: 0..<candidates.count, using: &random)]
    }

    private mutating func randomSongCue(for trackID: Int, before: Bool) -> DJTrackCue? {
        let candidates = djTrackCues.filter {
            guard $0.station == station.slug, $0.beforeCommercials != true else { return false }
            return before ? $0.nextTrackID == trackID : $0.previousTrackID == trackID
        }
        guard !candidates.isEmpty else { return nil }
        return candidates[Int.random(in: 0..<candidates.count, using: &random)]
    }

#if DEBUG
    private func makeDebugTrackIDs() -> [Int] {
        let weatherClips = (station.clips["dj_general"] ?? []).filter { clip in
            switch weatherPreset {
            case .sunny: clip.weather == "good"
            case .rainy: clip.weather == "bad"
            case .both: clip.weather == "good" || clip.weather == "bad"
            case .off: false
            }
        }
        let djClips = (station.clips["dj_intro"] ?? []) + (station.clips["dj_outro"] ?? [])
        var trackIDs = [Self.debugShatteredDreamsTrackID]

        func hasFittingClip(_ song: RadioSong, clips: [RadioClip]) -> Bool {
            let windows = [song.intro, song.outro].compactMap { $0 }
            return windows.contains { window in
                guard window.count >= 2 else { return false }
                let duration = window[1] - window[0]
                return clips.contains {
                    duration >= 2
                        && $0.duration <= duration + 0.3
                        && $0.duration >= min(2.5, duration * 0.35)
                }
            }
        }

        for clips in [djClips, weatherClips, djClips, weatherClips] {
            guard let song = station.songs.first(where: {
                !trackIDs.contains($0.trackID) && hasFittingClip($0, clips: clips)
            }) else { continue }
            trackIDs.append(song.trackID)
        }
        return trackIDs
    }

    private mutating func debugVoiceOver(
        for song: RadioSong,
        line: String,
        begin: Double
    ) -> RadioVoiceOver? {
        let weatherClips = (station.clips["dj_general"] ?? []).filter { clip in
            switch weatherPreset {
            case .sunny: clip.weather == "good"
            case .rainy: clip.weather == "bad"
            case .both: clip.weather == "good" || clip.weather == "bad"
            case .off: false
            }
        }
        let windows: [(name: String, values: [Double]?, pool: String)] = [
            ("intro", song.intro, "dj_intro"),
            ("outro", song.outro, "dj_outro")
        ]

        for window in windows {
            guard let values = window.values, values.count >= 2 else { continue }
            let windowDuration = values[1] - values[0]
            let clips = line == "weather"
                ? weatherClips
                : (station.clips[window.pool] ?? [])
            guard let clip = fittingClip(clips, window: windowDuration) else { continue }
            let start = max(begin + values[0], begin + values[1] - clip.duration)
            let end = min(begin + values[1], start + clip.duration)
            guard end > start else { continue }
            lastDJLine[line == "weather" ? "weather" : window.name] = start
            return RadioVoiceOver(
                file: clip.file,
                start: start - begin,
                end: end - begin,
                headroom: clip.headroom,
                kind: line == "weather" ? "weather" : window.name
            )
        }
        return nil
    }
#endif

    private mutating func selectVoiceOver(
        lineType: String,
        window: [Double]?,
        begin: Double,
        songDuration: Double,
        currentCategory: String,
        nextCategory: String?
    ) -> RadioVoiceOver? {
        guard let window, window.count >= 2 else { return nil }
        let windowStart = max(0, window[0])
        let windowEnd = min(begin + window[1], begin + songDuration)
        let windowDuration = windowEnd - (begin + windowStart)
        guard windowDuration >= 2 else { return nil }

        let tableName = rules.stations?[station.slug] ?? rules.defaultTable ?? ""
        let lineSet = rules.djLines?[tableName]
        let options = lineType == "intro" ? lineSet?.intro : lineSet?.outro
        let hour = hourAt(begin + windowStart)
        let optionLines: [(option: DJLineOption, clips: [RadioClip], weight: Double, modifier: Double)]?
        if let options {
            optionLines = options.compactMap { option in
                guard let clips = clips(for: option.line, hour: hour),
                      clips.contains(where: { fits($0, window: windowDuration) }) else {
                    return nil
                }
                var weight = 1.0
                var modifier = 1.0
                for condition in option.conditions ?? [] {
                    guard let factor = voiceConditionFactor(
                        condition,
                        at: begin + windowStart,
                        hour: hour,
                        currentCategory: currentCategory,
                        nextCategory: nextCategory
                    ) else { continue }
                    if condition.modifier == true {
                        modifier *= factor
                    } else {
                        weight *= factor
                    }
                    if weight == 0 { break }
                }
                return weight > 0 ? (option, clips, weight, modifier) : nil
            }
        } else {
            let introKey = lineType == "intro" ? "dj_intro" : "dj_outro"
            let direct = station.clips[introKey] ?? []
            let plain = (station.clips["dj_general"] ?? []).filter {
                $0.weather == nil && $0.timeOfDay == nil
            }
            let fallback = !direct.isEmpty ? direct : plain
            optionLines = fallback.isEmpty ? nil : [(DJLineOption(line: lineType, conditions: nil), fallback, 1, 1)]
        }

        guard var weightedOptions = optionLines, !weightedOptions.isEmpty else { return nil }
        for index in weightedOptions.indices where weightedOptions[index].modifier != 1 {
            let modifier = weightedOptions[index].modifier
            for other in weightedOptions.indices where other != index {
                weightedOptions[other].weight *= modifier
            }
        }
        let total = weightedOptions.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var selection = Double.random(in: 0..<total, using: &random)
        var chosen = weightedOptions[weightedOptions.count - 1]
        for option in weightedOptions {
            selection -= option.weight
            if selection <= 0 {
                chosen = option
                break
            }
        }
        guard let clip = fittingClip(chosen.clips, window: windowDuration) else { return nil }
        let start = max(begin + windowStart, begin + window[1] - clip.duration)
        let end = min(begin + window[1], start + clip.duration)
        guard end > start else { return nil }
        lastDJLine[chosen.option.line] = start
        return RadioVoiceOver(
            file: clip.file,
            start: start - begin,
            end: end - begin,
            headroom: clip.headroom,
            kind: chosen.option.line
        )
    }

    private func clips(for line: String, hour: Double) -> [RadioClip]? {
        switch line {
        case "intro":
            return station.clips["dj_intro"] ?? []
        case "outro":
            return station.clips["dj_outro"] ?? []
        case "time":
            let part = timeOfDay(hour)
            return (station.clips["dj_general"] ?? []).filter { $0.timeOfDay == part }
        case "weather":
            return (station.clips["dj_general"] ?? []).filter { clip in
                switch weatherPreset {
                case .sunny: clip.weather == "good"
                case .rainy: clip.weather == "bad"
                case .both: clip.weather == "good" || clip.weather == "bad"
                case .off: false
                }
            }
        default:
            return nil
        }
    }

    private func voiceConditionFactor(
        _ condition: RuleCondition,
        at time: Double,
        hour: Double,
        currentCategory: String,
        nextCategory: String?
    ) -> Double? {
        switch condition.type {
        case "const":
            return condition.value ?? 1
        case "secondsSinceLine":
            guard let line = condition.line else { return nil }
            return lastDJLine[line].map { curveValue(condition.curve, at: time - $0) } ?? (condition.never ?? 1)
        case "currentIs":
            let current = isMusic(currentCategory) ? "MUSIC" : currentCategory
            return current == condition.category ? (condition.yes ?? 1) : (condition.no ?? 1)
        case "nextIs":
            let next = nextCategory.map { isMusic($0) ? "MUSIC" : $0 }
            return next == condition.category ? (condition.yes ?? 1) : (condition.no ?? 1)
        case "hourOfDay":
            return curveValue(condition.curve, at: hour)
        default:
            return nil
        }
    }

    private func fits(_ clip: RadioClip, window: Double) -> Bool {
        window >= 2 && clip.duration <= window + 0.3 && clip.duration >= min(2.5, window * 0.35)
    }

    private mutating func fittingClip(_ clips: [RadioClip], window: Double) -> RadioClip? {
        var fitting = clips.filter { fits($0, window: window) }
        guard !fitting.isEmpty else { return nil }
        fitting.sort { $0.duration > $1.duration }
        let count = max(4, Int(ceil(Double(fitting.count) / 2)))
        return fitting[Int.random(in: 0..<min(count, fitting.count), using: &random)]
    }

    private func hourAt(_ clock: Double) -> Double {
        let date = startTime.addingTimeInterval(clock)
        let components = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double(components.hour ?? 0)
            + Double(components.minute ?? 0) / 60
            + Double(components.second ?? 0) / 3600
    }

    private func timeOfDay(_ hour: Double) -> String {
        switch hour {
        case 5..<12: "morning"
        case 12..<17: "afternoon"
        case 17..<22: "evening"
        default: "night"
        }
    }

    private mutating func nextTalkItem() -> RadioProgramItem? {
        if !talkEpisodes.isEmpty {
            let item = talkEpisodes[talkEpisodePosition % talkEpisodes.count]
            talkEpisodePosition += 1
            talkBreakDue = true
            record(item, category: "TALK")
            return item
        }
        guard !station.songs.isEmpty else { return nil }
        let song = nextFromPool("MUSIC")
        if let song {
            record(song, category: "MUSIC")
            if Double.random(in: 0..<1, using: &random) < 0.5,
               let ident = nextFromPool("IDENT") {
                pendingItems.append(PendingRadioItem(item: ident, category: "IDENT"))
            }
        }
        return song
    }

    private mutating func nextTalkAd() -> RadioProgramItem? {
        guard !talkAds.isEmpty else { return nil }
        let position = (count + pendingItems.count) % talkAds.count
        return talkAds[position]
    }

    private mutating func chooseCategory() -> String {
        let tableName = rules.stations?[station.slug] ?? rules.defaultTable ?? ""
        let table = rules.tables?[tableName]
        let row = (previousCategory.flatMap { table?.transitions[$0] })
            ?? table?.start
            ?? table?.transitions["MUSIC"]
            ?? []

        var options: [(category: String, weight: Double, modifier: Double)] = []
        for option in row where isAvailable(option.category) {
            var weight = 1.0
            var modifier = 1.0
            var hasCondition = false
            for condition in option.conditions ?? [] {
                guard let factor = conditionFactor(condition) else { continue }
                hasCondition = true
                if condition.modifier == true {
                    modifier *= factor
                } else {
                    weight *= factor
                }
                if weight == 0 { break }
            }
            if hasCondition, weight > 0 {
                options.append((option.category, weight, modifier))
            }
        }
        for index in options.indices where options[index].modifier != 1 {
            let modifier = options[index].modifier
            for other in options.indices where other != index {
                options[other].weight *= modifier
            }
        }
        let total = options.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return "MUSIC" }
        var pick = Double.random(in: 0..<total, using: &random)
        for option in options {
            pick -= option.weight
            if pick <= 0 {
                return resolvedCategory(option.category)
            }
        }
        return "MUSIC"
    }

    private mutating func conditionFactor(_ condition: RuleCondition) -> Double? {
        switch condition.type {
        case "const":
            return condition.value ?? 1
        case "secondsSince":
            let last = condition.category.flatMap { lastPlayed[$0]?.time }
            return curveValue(condition.curve, at: last.map { clock - $0 } ?? clock + 3600)
        case "runLength":
            guard let table = condition.table, !table.isEmpty else { return -1 }
            let value = previousCategory == condition.category ? runLength : 0
            return table[min(max(Int(value), 0), table.count - 1)]
        case "playerStation":
            return condition.yes ?? 1
        case "hourOfDay":
            let components = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
            let hour = Double(components.hour ?? 0)
                + Double(components.minute ?? 0) / 60
                + Double(components.second ?? 0) / 3600
            return curveValue(condition.curve, at: hour)
        default:
            return nil
        }
    }

    private func curveValue(_ points: [[Double]]?, at value: Double) -> Double {
        guard let points, !points.isEmpty else { return 1 }
        guard let first = points.first, first.count >= 2 else { return 1 }
        if value <= first[0] { return first[1] }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            guard previous.count >= 2, current.count >= 2 else { continue }
            if value <= current[0] {
                let span = max(0.000000001, current[0] - previous[0])
                return previous[1] + (current[1] - previous[1]) * (value - previous[0]) / span
            }
        }
        return points.last?.last ?? 1
    }

    private func isAvailable(_ category: String) -> Bool {
        let canonicalCategory = categoryPoolName(category)
        let name = isMusic(canonicalCategory) ? "MUSIC" : canonicalCategory
        return !(pools[name] ?? []).isEmpty
    }

    private func resolvedCategory(_ category: String) -> String {
        let canonicalCategory = categoryPoolName(category)
        if isAvailable(canonicalCategory) { return canonicalCategory }
        if canonicalCategory == "WEATHER", isAvailable("ADVERT") { return "ADVERT" }
        if canonicalCategory == "TO_NEWS", isAvailable("NEWS") { return "NEWS" }
        return "MUSIC"
    }

    private func categoryPoolName(_ category: String) -> String {
        switch category {
        case "CAT_8002A72F":
            "ADVERT"
        default:
            category
        }
    }

    private func isMusic(_ category: String) -> Bool {
        ["MUSIC", "MUSIC_NIGHT", "MUSIC_DJ2"].contains(category)
    }

    private mutating func nextFromPool(_ category: String) -> RadioProgramItem? {
        let key = isMusic(category) ? "MUSIC" : category
        guard let items = pools[key], !items.isEmpty else { return nil }
        let position = positions[key, default: 0] % items.count
        positions[key] = position + 1
        return items[position]
    }

    private mutating func record(_ item: RadioProgramItem, category: String) {
        clock += item.duration
        count += 1
        lastPlayed[category] = (clock, count)
        runLength = previousCategory == category ? runLength + 1 : 1
        previousCategory = category
    }

    private mutating func recordCue(_ item: RadioProgramItem, category: String) {
        clock += item.duration
        count += 1
        lastPlayed[category] = (clock, count)
    }

    private func items(_ clips: [RadioClip], category: String) -> [RadioProgramItem] {
        clips.map {
            RadioProgramItem(
                file: $0.file,
                title: category == "Weasel News" ? "Weasel News bulletin" : category,
                detail: URL(fileURLWithPath: $0.file).deletingPathExtension().lastPathComponent,
                category: category,
                duration: $0.duration,
                headroom: $0.headroom
            )
        }
    }
}
