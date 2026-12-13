import Foundation

enum RadioWeatherPreset: String, CaseIterable, Identifiable {
    case sunny
    case rainy
    case both
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sunny: "Sunny / clear"
        case .rainy: "Rain / storms"
        case .both: "Both"
        case .off: "No weather lines"
        }
    }

    var subtitle: String {
        switch self {
        case .sunny: "Uses the source library’s “good weather” DJ lines."
        case .rainy: "Uses the source library’s “bad weather” DJ lines."
        case .both: "Uses both clear-weather and rain-weather DJ lines."
        case .off: "Weather-specific DJ lines are skipped."
        }
    }
}

struct RadioLibrary: Decodable {
    let stations: [RadioStation]
    let shared: SharedPools
}

struct PodcastCatalog: Decodable {
    let shows: [RadioShow]
}

struct RadioShow: Decodable, Identifiable {
    let id: String
    let name: String
    let host: String
    let station: String
    let slug: String?
    let episodes: [RadioEpisode]
}

struct RadioEpisode: Decodable, Identifiable {
    let id: String
    let title: String
    let file: String?
    let duration: Double?
    let chapters: [RadioChapter]?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case file
        case duration = "dur"
        case chapters
    }
}

struct RadioChapter: Decodable {
    let part: Int
    let start: Double
    let source: String

    private enum CodingKeys: String, CodingKey {
        case part
        case start
        case source = "src"
    }
}

struct SharedPools: Decodable {
    let ad: [RadioClip]
    let news: [RadioClip]

    init(ad: [RadioClip], news: [RadioClip]) {
        self.ad = ad
        self.news = news
    }

    private enum CodingKeys: String, CodingKey {
        case ad
        case news
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ad = try container.decodeIfPresent([RadioClip].self, forKey: .ad) ?? []
        news = try container.decodeIfPresent([RadioClip].self, forKey: .news) ?? []
    }
}

struct RadioStation: Decodable, Identifiable {
    var name: String
    let slug: String
    let mode: String
    let songs: [RadioSong]
    let clips: [String: [RadioClip]]
    let mixes: [RadioMix]
    var index = 0
    var genre: String?
    var hosts: [RadioHost] = []

    var id: String { slug }
    var displayName: String { name }

    private enum CodingKeys: String, CodingKey {
        case name
        case slug
        case mode
        case songs
        case clips
        case mixes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        slug = try container.decode(String.self, forKey: .slug)
        mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? "music"
        songs = try container.decodeIfPresent([RadioSong].self, forKey: .songs) ?? []
        clips = try container.decodeIfPresent([String: [RadioClip]].self, forKey: .clips) ?? [:]
        mixes = try container.decodeIfPresent([RadioMix].self, forKey: .mixes) ?? []
    }
}

struct RadioSong: Decodable, Identifiable {
    let file: String
    let trackID: Int
    let duration: Double
    let intro: [Double]?
    let outro: [Double]?
    let source: String
    let headroom: Double?

    var id: String { file }

    private enum CodingKeys: String, CodingKey {
        case file
        case trackID = "trackid"
        case duration = "dur"
        case intro
        case outro
        case source = "src"
        case headroom
    }
}

struct RadioClip: Decodable, Identifiable {
    let file: String
    let duration: Double
    let source: String?
    let headroom: Double?
    let weather: String?
    let timeOfDay: String?

    var id: String { file }

    private enum CodingKeys: String, CodingKey {
        case file
        case duration = "dur"
        case source = "src"
        case headroom
        case weather
        case timeOfDay = "tod"
    }
}

struct RadioMix: Decodable, Identifiable {
    let title: String
    let duration: Double
    let parts: [RadioMixPart]

    var id: String { title }

    private enum CodingKeys: String, CodingKey {
        case title
        case duration = "dur"
        case parts
    }
}

struct RadioMixPart: Decodable {
    let file: String
    let duration: Double
    let trackID: Int
    let source: String
    let headroom: Double?

    private enum CodingKeys: String, CodingKey {
        case file
        case duration = "dur"
        case trackID = "trackid"
        case source = "src"
        case headroom
    }
}

struct TrackTitle: Decodable {
    let title: String
    let artist: String
}

struct DJTrackCue: Decodable {
    let station: String
    let clip: String
    let nextTrackID: Int?
    let previousTrackID: Int?
    let beforeCommercials: Bool?

    private enum CodingKeys: String, CodingKey {
        case station
        case clip
        case nextTrackID = "nextTrackID"
        case previousTrackID = "previousTrackID"
        case beforeCommercials = "beforeCommercials"
    }
}

struct StationInfoCatalog: Decodable {
    let stations: [String: StationInfo]
}

struct StationInfo: Decodable {
    let genre: String?
    let hosts: [RadioHost]?
}

struct RadioHost: Decodable {
    let name: String
    let role: String?
}

struct RadioRules: Decodable {
    let tuneInStart: [Double]?
    let djIntroChance: Double?
    let djOutroChance: Double?
    let noAdverts: [String]?
    let mixSchedule: MixSchedule?
    let defaultTable: String?
    let stations: [String: String]?
    let tables: [String: RuleTable]?
    let djLines: [String: DJLineSet]?
}

struct DJLineSet: Decodable {
    let intro: [DJLineOption]?
    let outro: [DJLineOption]?
}

struct DJLineOption: Decodable {
    let line: String
    let conditions: [RuleCondition]?
}

struct MixSchedule: Decodable {
    let everyHours: Double?
    let firstAfterMinutes: Double?
}

struct RuleTable: Decodable {
    let start: [RuleOption]?
    let transitions: [String: [RuleOption]]
}

struct RuleOption: Decodable {
    let category: String
    let conditions: [RuleCondition]?

    private enum CodingKeys: String, CodingKey {
        case category = "cat"
        case conditions
    }
}

struct RuleCondition: Decodable {
    let type: String
    let category: String?
    let line: String?
    let never: Double?
    let value: Double?
    let curve: [[Double]]?
    let table: [Double]?
    let yes: Double?
    let no: Double?
    let modifier: Bool?

    private enum CodingKeys: String, CodingKey {
        case type
        case category = "cat"
        case line
        case never
        case value
        case curve
        case table
        case yes
        case no
        case modifier
    }
}

struct RadioProgramItem: Identifiable {
    let id = UUID()
    let file: String
    let title: String
    let detail: String
    let category: String
    let duration: Double
    let headroom: Double?
    var voiceOvers: [RadioVoiceOver] = []
}

struct RadioVoiceOver: Identifiable {
    let id = UUID()
    let file: String
    let start: Double
    let end: Double
    let headroom: Double?
    let kind: String
}
