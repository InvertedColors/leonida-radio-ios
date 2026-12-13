import SwiftUI
import MediaPlayer
import UIKit
import UniformTypeIdentifiers

@main
struct GTA6RadioApp: App {
    @State private var library = RadioLibraryStore()
    @State private var playback = RadioPlaybackModel()

    var body: some Scene {
        WindowGroup {
            RadioHomeView()
                .environment(library)
                .environment(playback)
        }
    }
}

private enum RadioPalette {
    static let background = adaptive(
        light: UIColor(red: 1, green: 0.929, blue: 0.827, alpha: 1),
        dark: UIColor(red: 0.035, green: 0.055, blue: 0.09, alpha: 1)
    )
    static let backgroundHighlight = adaptive(
        light: UIColor(red: 1, green: 0.957, blue: 0.89, alpha: 1),
        dark: UIColor(red: 0.055, green: 0.075, blue: 0.12, alpha: 1)
    )
    static let panel = adaptive(
        light: UIColor(red: 1, green: 0.985, blue: 0.995, alpha: 1),
        dark: UIColor(red: 0.075, green: 0.105, blue: 0.16, alpha: 1)
    )
    static let panelHighlight = adaptive(
        light: UIColor(red: 1, green: 0.914, blue: 0.808, alpha: 1),
        dark: UIColor(red: 0.10, green: 0.17, blue: 0.24, alpha: 1)
    )
    static let cyan = adaptive(
        light: UIColor(red: 0.78, green: 0.12, blue: 0.61, alpha: 1),
        dark: UIColor(red: 0.36, green: 0.91, blue: 0.93, alpha: 1)
    )
    static let amber = adaptive(
        light: UIColor(red: 0.83, green: 0.38, blue: 0.09, alpha: 1),
        dark: UIColor(red: 0.98, green: 0.68, blue: 0.30, alpha: 1)
    )
    static let muted = adaptive(
        light: UIColor(red: 0.43, green: 0.34, blue: 0.46, alpha: 1),
        dark: UIColor(red: 0.57, green: 0.63, blue: 0.72, alpha: 1)
    )
    static let text = adaptive(
        light: UIColor(red: 0.16, green: 0.10, blue: 0.20, alpha: 1),
        dark: .white
    )
    static let onAccent = adaptive(light: .white, dark: UIColor(red: 0.035, green: 0.055, blue: 0.09, alpha: 1))
    static let border = adaptive(
        light: UIColor(red: 0.46, green: 0.19, blue: 0.40, alpha: 0.13),
        dark: UIColor.white.withAlphaComponent(0.08)
    )

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

private struct LavaLampBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flow = false

    private let purple = Color(red: 0.608, green: 0.333, blue: 0.776)
    private let pink = Color(red: 0.965, green: 0.282, blue: 0.675)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [RadioPalette.background, RadioPalette.backgroundHighlight],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(purple.opacity(0.34))
                    .frame(width: geometry.size.width * 0.9, height: geometry.size.height * 0.58)
                    .blur(radius: 62)
                    .scaleEffect(flow ? 1.08 : 0.86)
                    .offset(
                        x: flow ? geometry.size.width * 0.22 : -geometry.size.width * 0.2,
                        y: flow ? -geometry.size.height * 0.2 : geometry.size.height * 0.16
                    )
                Circle()
                    .fill(pink.opacity(0.32))
                    .frame(width: geometry.size.width * 0.82, height: geometry.size.height * 0.56)
                    .blur(radius: 58)
                    .scaleEffect(flow ? 0.84 : 1.1)
                    .offset(
                        x: flow ? -geometry.size.width * 0.24 : geometry.size.width * 0.18,
                        y: flow ? geometry.size.height * 0.2 : -geometry.size.height * 0.18
                    )
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) {
                flow = true
            }
        }
    }
}

private struct RadioHomeView: View {
    @Environment(RadioLibraryStore.self) private var library
    @Environment(RadioPlaybackModel.self) private var playback
    @State private var isImporterPresented = false
    @State private var isSettingsPresented = false
    @State private var selectedBand = 0
    @State private var expandedShows: Set<String> = []
    @AppStorage("radio.appearance") private var appearance = "system"
    @AppStorage("radio.favoriteStationIDs") private var favoriteStationIDs = ""
    @AppStorage("radio.favoriteEpisodeFiles") private var favoriteEpisodeFilesStorage = ""
    @AppStorage("radio.weatherPreset") private var weatherPreset = RadioWeatherPreset.sunny.rawValue
    @AppStorage("radio.noDJOverSong") private var noDJOverSong = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if isSettingsPresented {
                        settingsPage
                    } else {
                        header
                        if library.hasLibrary {
                            nowPlaying
                            Picker("Playback type", selection: $selectedBand) {
                                Text("Radio").tag(0)
                                Text("On Demand").tag(1)
                            }
                            .pickerStyle(.segmented)
                            if selectedBand == 0 {
                                stationSection
                            } else {
                                demandSection
                            }
                            libraryButton
                        } else {
                            setupCard
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }
            .background {
                LavaLampBackground()
            }
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task { await library.importLibrary(from: url) }
                case .failure(let error):
                    library.errorMessage = error.localizedDescription
                }
            }
            .alert(
                "Radio Library",
                isPresented: Binding(
                    get: { library.errorMessage != nil || playback.errorMessage != nil },
                    set: { if !$0 { library.errorMessage = nil; playback.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {
                    library.errorMessage = nil
                    playback.errorMessage = nil
                }
            } message: {
                Text(library.errorMessage ?? playback.errorMessage ?? "")
            }
            .overlay {
                if library.isImporting {
                    importingOverlay
                }
            }
        }
        .tint(RadioPalette.cyan)
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: weatherPreset) { _, value in
            guard let preset = RadioWeatherPreset(rawValue: value) else { return }
            playback.setWeatherPreset(preset)
        }
        .onChange(of: noDJOverSong) { _, disabled in
            playback.setNoDJOverSong(disabled)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Vice City Radio")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(RadioPalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(library.stations.count) STATIONS · \(library.shows.count) PODCASTS · \(library.shared.ad.count) ADVERTS")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .tracking(0.55)
                    .foregroundStyle(RadioPalette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            Button {
                isSettingsPresented = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RadioPalette.cyan)
                    .frame(width: 42, height: 42)
                    .background(RadioPalette.cyan.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Settings")
        }
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button {
                    isSettingsPresented = false
                } label: {
                    Label("BACK", systemImage: "chevron.left")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(RadioPalette.cyan)
                }
                Spacer()
                Text("SETTINGS")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(RadioPalette.muted)
            }

            appearanceSettings
            weatherSettings
            workInProgressRow(
                title: "No news",
                subtitle: "Hide news segments from the broadcast.",
                symbol: "newspaper"
            )
            noDJOverSongSettings
            workInProgressRow(
                title: "No adverts / commercials",
                subtitle: "Skip adverts and commercial breaks.",
                symbol: "rectangle.stack"
            )
        }
        .padding(.top, 8)
    }

    private var appearanceSettings: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioPalette.cyan)
                .frame(width: 38, height: 38)
                .background(RadioPalette.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text("Appearance")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(RadioPalette.text)
                Text("Choose the app’s color mode.")
                    .font(.system(size: 11))
                    .foregroundStyle(RadioPalette.muted)
            }
            Spacer(minLength: 4)
            Picker("Appearance", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.menu)
            .tint(RadioPalette.cyan)
            .fixedSize()
        }
        .padding(13)
        .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private func workInProgressRow(title: String, subtitle: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioPalette.cyan)
                .frame(width: 38, height: 38)
                .background(RadioPalette.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(RadioPalette.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(RadioPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text("WORK IN PROGRESS")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(0.4)
                .foregroundStyle(RadioPalette.amber)
                .multilineTextAlignment(.trailing)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(RadioPalette.cyan)
            Text("Bring your radio library")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(RadioPalette.text)
            Text("This app plays your extracted local audio and station schedule. First, move the extracted “library” folder to the iPhone in Files, iCloud Drive, or AirDrop, then import it here.")
                .font(.system(size: 15))
                .foregroundStyle(RadioPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("The library is about 5 GB. It is copied into the app for reliable offline playback.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RadioPalette.amber)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                isImporterPresented = true
            } label: {
                Label("Choose library folder", systemImage: "folder")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(RadioPalette.cyan)
            .foregroundStyle(RadioPalette.onAccent)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private var nowPlaying: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(playback.isPlaying ? "ON AIR" : "RADIO", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(RadioPalette.cyan)
                Spacer()
                if !displayedCurrentItemCategory.isEmpty {
                    Text(displayedCurrentItemCategory)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(RadioPalette.muted)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 14) {
                if let station = playback.currentStation {
                    StationArtwork(station: station, library: library)
                        .frame(width: 78, height: 78)
                } else {
                    Image("RadioAppArtwork")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 78, height: 78)
                }

                VStack(alignment: .leading, spacing: 5) {
                    if playback.currentItem?.category != "Station ident" {
                        Text(displayedStationName)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(RadioPalette.amber)
                            .lineLimit(1)
                    }
                    Text(displayedCurrentItemTitle)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            playback.currentItem?.category == "Station ident"
                                ? RadioPalette.amber
                                : RadioPalette.text
                        )
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .allowsTightening(true)
                    Text(displayedCurrentItemSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(RadioPalette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }

            VStack(spacing: 5) {
                Slider(
                    value: Binding(
                        get: { playback.elapsed },
                        set: { playback.seek(to: $0) }
                    ),
                    in: 0...max(playback.duration, 1)
                )
                .tint(RadioPalette.cyan)
                .overlay {
                    GeometryReader { geometry in
                        ForEach(playback.isVoiceOverMixActive ? playback.currentItem?.voiceOvers ?? [] : []) { voiceOver in
                            let start = min(max(voiceOver.start / max(playback.duration, 1), 0), 1)
                            let end = min(max(voiceOver.end / max(playback.duration, 1), start), 1)
                            Capsule()
                                .fill(RadioPalette.amber)
                                .frame(
                                    width: max(3, (end - start) * geometry.size.width),
                                    height: 6
                                )
                                .position(
                                    x: (start + end) / 2 * geometry.size.width,
                                    y: geometry.size.height / 2
                                )
                        }
                    }
                    .allowsHitTesting(false)
                }
                .accessibilityLabel("Audio progress; amber markers indicate DJ voice-over")
                if playback.voiceOverMixUnavailable {
                    Text("DJ over song mixes unavailable when connected to airplay audio")
                        .font(.system(size: 10))
                        .foregroundStyle(RadioPalette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(timeString(playback.elapsed))
                    Spacer()
                    Text(timeString(playback.duration))
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(RadioPalette.muted)
            }

            HStack(spacing: 22) {
                Spacer()
                Button(action: playback.playPrevious) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(RadioPalette.text.opacity(0.75))
                }
                .accessibilityLabel("Play previous audio item")
                Button(action: playback.togglePlayback) {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(RadioPalette.onAccent)
                        .frame(width: 54, height: 54)
                        .background(RadioPalette.cyan, in: Circle())
                }
                .accessibilityLabel(playback.isPlaying ? "Pause radio" : "Play radio")
                Button(action: playback.skip) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(RadioPalette.text.opacity(0.75))
                }
                .accessibilityLabel("Skip to next programme item")
                Spacer()
                SystemAudioControls()
                    .frame(width: 128, height: 32)
                    .accessibilityLabel("System volume and AirPlay output")
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [RadioPalette.panelHighlight, RadioPalette.panel],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private var displayedCurrentItemTitle: String {
        guard let item = playback.currentItem else { return "The dial is yours" }
        if item.category == "Now playing" {
            return item.title.components(separatedBy: " — ").first ?? item.title
        }
        if item.category == "Station ident", let station = playback.currentStation {
            return station.name.uppercased()
        }
        return item.title
    }

    private var displayedCurrentItemSubtitle: String {
        guard let item = playback.currentItem else {
            return "Select a station below to start the broadcast."
        }
        if item.category == "Now playing" {
            let parts = item.title.components(separatedBy: " — ")
            if parts.count > 1 {
                return parts.dropFirst().joined(separator: " — ")
            }
        }
        return item.detail
    }

    private var displayedCurrentItemCategory: String {
        guard let item = playback.currentItem else { return "SELECT A STATION" }
        return item.category == "Station ident" ? "" : item.category.uppercased()
    }

    private var displayedStationName: String {
        guard let station = playback.currentStation else {
            return playback.currentItem?.category == "Podcast" ? "ON DEMAND" : "Choose a station"
        }
        return station.name
    }

    private var preferredColorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private var weatherSettings: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud.sun.rain")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioPalette.cyan)
                .frame(width: 38, height: 38)
                .background(RadioPalette.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text("DJ Weather")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(RadioPalette.text)
                Text(selectedWeatherPreset.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(RadioPalette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Picker("DJ weather", selection: $weatherPreset) {
                ForEach(RadioWeatherPreset.allCases) { preset in
                    Text(preset.title).tag(preset.rawValue)
                }
            }
            .pickerStyle(.menu)
            .tint(RadioPalette.cyan)
            .labelsHidden()
            .fixedSize()
        }
        .padding(13)
        .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private var noDJOverSongSettings: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioPalette.cyan)
                .frame(width: 38, height: 38)
                .background(RadioPalette.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                Text("No DJ over song")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(RadioPalette.text)
                Text("Turn off DJ voice-over mixes.")
                    .font(.system(size: 11))
                    .foregroundStyle(RadioPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("No DJ over song", isOn: $noDJOverSong)
                .labelsHidden()
                .tint(RadioPalette.cyan)
                .accessibilityLabel("No DJ over song")
        }
        .padding(13)
        .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(RadioPalette.border, lineWidth: 1)
        }
    }

    private var selectedWeatherPreset: RadioWeatherPreset {
        RadioWeatherPreset(rawValue: weatherPreset) ?? .sunny
    }

    private var stationSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            favoritesSection
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("THE DIAL")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .tracking(1.6)
                        .foregroundStyle(RadioPalette.text)
                    Spacer()
                    Text("\(library.stations.count) STATIONS")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(RadioPalette.muted)
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(library.stations) { station in
                        stationCard(for: station)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        if !favoriteStations.isEmpty || !favoriteEpisodes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("FAVORITES")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(RadioPalette.text)
                if !favoriteStations.isEmpty {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(favoriteStations) { station in
                            stationCard(for: station)
                        }
                    }
                }
                if !favoriteEpisodes.isEmpty {
                    Text("ON DEMAND")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(RadioPalette.muted)
                    VStack(spacing: 0) {
                        ForEach(favoriteEpisodes) { favorite in
                            episodeRow(
                                show: favorite.show,
                                episode: favorite.episode,
                                file: favorite.file,
                                duration: favorite.duration,
                                showsShowName: true
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 15))
                }
            }
        }
    }

    private var favoriteStationSlugs: Set<String> {
        Set(favoriteStationIDs.split(separator: ",").map(String.init))
    }

    private var favoriteStations: [RadioStation] {
        library.stations.filter { favoriteStationSlugs.contains($0.slug) }
    }

    private func stationCard(for station: RadioStation) -> some View {
        StationCard(
            station: station,
            library: library,
            isSelected: playback.currentStation?.slug == station.slug,
            isFavorite: favoriteStationSlugs.contains(station.slug),
            onSelect: { playback.tune(to: station, using: library) },
            onToggleFavorite: { toggleFavorite(station) }
        )
    }

    private func toggleFavorite(_ station: RadioStation) {
        var favorites = favoriteStationSlugs
        if !favorites.insert(station.slug).inserted {
            favorites.remove(station.slug)
        }
        favoriteStationIDs = favorites.sorted().joined(separator: ",")
    }

    private var demandSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("PODCASTS & SHOWS")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(RadioPalette.text)
                Spacer()
                Text("\(library.shows.reduce(0) { $0 + $1.episodes.filter { $0.file != nil }.count }) EPISODES")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1)
                    .foregroundStyle(RadioPalette.muted)
            }
            onDemandFavoritesSection

            ForEach(library.shows) { show in
                DisclosureGroup(isExpanded: showExpansionBinding(for: show)) {
                    VStack(spacing: 0) {
                        ForEach(show.episodes) { episode in
                            if let file = episode.file, let duration = episode.duration {
                                episodeRow(show: show, episode: episode, file: file, duration: duration)
                            }
                        }
                    }
                    .padding(.leading, 6)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(RadioPalette.amber)
                            .frame(width: 26, height: 26)
                            .background(RadioPalette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(show.name)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(RadioPalette.text)
                            Text("\(show.host) · \(show.station)")
                                .font(.system(size: 10))
                                .foregroundStyle(RadioPalette.muted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(show.episodes.filter { $0.file != nil }.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(RadioPalette.muted)
                    }
                    .padding(12)
                    .contentShape(Rectangle())
                }
                .tint(RadioPalette.cyan)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 15))
            }
        }
    }

    @ViewBuilder
    private var onDemandFavoritesSection: some View {
        if !favoriteEpisodes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("FAVORITES")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(RadioPalette.text)
                VStack(spacing: 0) {
                    ForEach(favoriteEpisodes) { favorite in
                        episodeRow(
                            show: favorite.show,
                            episode: favorite.episode,
                            file: favorite.file,
                            duration: favorite.duration,
                            showsShowName: true
                        )
                    }
                }
                .padding(.horizontal, 12)
                .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 15))
            }
        }
    }

    private var favoriteEpisodeFiles: Set<String> {
        Set(favoriteEpisodeFilesStorage.split(separator: "\n").map(String.init))
    }

    private var favoriteEpisodes: [FavoriteEpisode] {
        library.shows.flatMap { show in
            show.episodes.compactMap { episode in
                guard let file = episode.file,
                      let duration = episode.duration,
                      favoriteEpisodeFiles.contains(file) else { return nil }
                return FavoriteEpisode(file: file, show: show, episode: episode, duration: duration)
            }
        }
    }

    private func episodeRow(
        show: RadioShow,
        episode: RadioEpisode,
        file: String,
        duration: Double,
        showsShowName: Bool = false
    ) -> some View {
        let isCurrent = playback.currentItem?.category == "Podcast" && playback.currentItem?.file == file
        let isFavorite = favoriteEpisodeFiles.contains(file)
        return HStack(spacing: 12) {
            Button {
                selectedBand = 1
                playback.playOnDemand(show: show, episode: episode, using: library)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isCurrent ? "waveform" : "play.circle")
                        .font(.system(size: 19))
                        .foregroundStyle(isCurrent ? RadioPalette.amber : RadioPalette.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(episode.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RadioPalette.text)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            if isCurrent {
                                Text("NOW PLAYING")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .tracking(0.5)
                                    .foregroundStyle(RadioPalette.amber)
                            }
                            Text(showsShowName ? "\(show.name) · \(timeString(duration))" : timeString(duration))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(RadioPalette.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                toggleFavoriteEpisode(file)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isFavorite ? RadioPalette.amber : RadioPalette.muted)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Remove \(episode.title) from favorites" : "Add \(episode.title) to favorites")
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(RadioPalette.border)
                .frame(height: 1)
        }
    }

    private func toggleFavoriteEpisode(_ file: String) {
        var favorites = favoriteEpisodeFiles
        if !favorites.insert(file).inserted {
            favorites.remove(file)
        }
        favoriteEpisodeFilesStorage = favorites.sorted().joined(separator: "\n")
    }

    private func showExpansionBinding(for show: RadioShow) -> Binding<Bool> {
        Binding(
            get: { expandedShows.contains(show.id) },
            set: { isExpanded in
                if isExpanded {
                    expandedShows.insert(show.id)
                } else {
                    expandedShows.remove(show.id)
                }
            }
        )
    }

    private var libraryButton: some View {
        Button {
            isImporterPresented = true
        } label: {
            Label("Replace imported library", systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RadioPalette.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private var importingOverlay: some View {
        ZStack {
            Color.black.opacity(0.68).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .tint(RadioPalette.cyan)
                    .scaleEffect(1.25)
                Text("IMPORTING LIBRARY")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(RadioPalette.cyan)
                Text(library.importMessage ?? "Copying audio files…")
                    .font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(RadioPalette.text.opacity(0.75))
            }
            .padding(26)
            .frame(maxWidth: 300)
            .background(RadioPalette.panel, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20).stroke(RadioPalette.border, lineWidth: 1)
            }
        }
        .ignoresSafeArea()
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

private struct SystemAudioControls: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsVolumeSlider = true
        view.tintColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.36, green: 0.91, blue: 0.93, alpha: 1)
                : UIColor(red: 0.78, green: 0.12, blue: 0.61, alpha: 1)
        }
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

private struct FavoriteEpisode: Identifiable {
    let file: String
    let show: RadioShow
    let episode: RadioEpisode
    let duration: Double

    var id: String { file }
}

private struct StationCard: View {
    let station: RadioStation
    let library: RadioLibraryStore
    let isSelected: Bool
    let isFavorite: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: onSelect) {
                    StationArtwork(station: station, library: library)
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isFavorite ? RadioPalette.amber : RadioPalette.muted)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorite ? "Remove \(station.name) from favorites" : "Add \(station.name) to favorites")
            }
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(RadioPalette.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)
                        .allowsTightening(true)
                        .multilineTextAlignment(.leading)
                    Text(station.genre?.uppercased() ?? station.mode.uppercased())
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundStyle(RadioPalette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? RadioPalette.cyan.opacity(0.12) : RadioPalette.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? RadioPalette.cyan.opacity(0.7) : RadioPalette.border, lineWidth: 1)
        }
    }
}

private struct StationArtwork: View {
    let station: RadioStation
    let library: RadioLibraryStore

    var body: some View {
        Group {
            if let root = library.rootURL,
               let image = UIImage(contentsOfFile: root.appendingPathComponent("logos/\(station.slug).png").path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image("RadioAppArtwork")
                    .resizable()
                    .scaledToFit()
            }
        }
    }
}
