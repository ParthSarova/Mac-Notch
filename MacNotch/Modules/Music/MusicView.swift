// MusicView.swift
// Now Playing panel: artwork, track info, progress, playback controls, output picker.

import SwiftUI
import Foundation

struct MusicView: View {
    @StateObject private var media = MediaRemoteService.shared
    @StateObject private var audio = AudioService.shared
    @StateObject private var lyrics = LyricsLookup()
    @State private var showOutputPicker = false

    private var palette: MediaArtworkPalette { media.artworkPalette }

    private var lyricsKey: String {
        [
            media.trackTitle ?? "",
            media.artistName ?? "",
            media.albumTitle ?? "",
            String(safeSeconds(media.trackDuration))
        ].joined(separator: "|")
    }

    /// The lyrics column only takes space when there is something to show.
    private var showsLyrics: Bool {
        media.trackTitle != nil && (lyrics.isLoading || !lyrics.lines.isEmpty)
    }

    var body: some View {
        Group {
            if media.trackTitle == nil {
                NowPlayingEmptyState(hint: media.detectionHint)
            } else {
                nowPlaying
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(AnimationConstants.snappy, value: showsLyrics)
        .task(id: lyricsKey) {
            await lyrics.fetchLyrics(
                title: media.trackTitle,
                artist: media.artistName,
                album: media.albumTitle,
                duration: media.trackDuration
            )
        }
        .onAppear { media.setInteractive(true) }
        .onDisappear {
            // Close the popover before its anchor view goes away when the notch collapses.
            showOutputPicker = false
            media.setInteractive(false)
        }
        .accessibilityElement(children: .contain)
    }

    private var nowPlaying: some View {
        // With lyrics showing the three columns share the width, so everything tightens a little.
        HStack(alignment: .center, spacing: showsLyrics ? 16 : 20) {
            Button {
                media.openCurrentMedia()
            } label: {
                ArtworkView(image: media.artwork, palette: palette, size: showsLyrics ? 108 : 116)
            }
            .buttonStyle(.plain)
            .help("Open the playing song or video")
            .accessibilityLabel(media.trackTitle.map { "Open \($0)" } ?? "Album artwork")
            .accessibilityHint("Shows the player that is playing this song")

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if let source = media.appName {
                        // The source name wins over the volume control when space is tight.
                        SourceLabel(media: media, source: source, palette: palette)
                            .layoutPriority(1)
                    }
                    Spacer(minLength: 8)
                    // Wide layout: inline slider here. With lyrics showing, the
                    // volume button sits at the right end of the controls instead.
                    if media.sourceVolume != nil && !showsLyrics {
                        SourceVolumeControl(media: media, palette: palette)
                    }
                }
                .padding(.bottom, 5)

                Text(media.trackTitle ?? "")
                    .font(.notch(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if let artist = media.artistName {
                    Text(artist)
                        .font(.notch(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                        .lineLimit(1)
                        .padding(.top, 2)
                }

                Spacer(minLength: 10)

                if media.trackDuration > 0 {
                    ScrubberView(
                        position: media.playbackPosition,
                        duration: media.trackDuration,
                        palette: palette
                    ) { pos in
                        media.seek(to: pos)
                    }
                    .id(media.trackGeneration)
                    .padding(.bottom, 6)
                }

                HStack(spacing: 0) {
                    outputButton
                    Spacer(minLength: 8)
                    PlaybackControlsView(media: media, compact: showsLyrics)
                    Spacer(minLength: 8)
                    // Mirrors the output button so the controls stay centred.
                    if media.sourceVolume != nil && showsLyrics {
                        SourceVolumeControl(media: media, palette: palette, compact: true)
                    } else {
                        Color.clear.frame(width: 28, height: 1)
                    }
                }
            }
            .frame(minWidth: 190, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if showsLyrics {
                MusicLyricsPanel(media: media, lookup: lyrics, palette: palette)
                    .frame(width: 184)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.vertical, 6)
    }

    private var outputButton: some View {
        Button {
            showOutputPicker.toggle()
        } label: {
            Image(systemName: "airplayaudio")
                .font(.notch(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help("Audio output: \(currentDeviceName)")
        .accessibilityLabel("Audio output, \(currentDeviceName)")
        .popover(isPresented: $showOutputPicker) {
            AudioOutputPickerView(audio: audio)
        }
    }

    private var currentDeviceName: String {
        audio.outputDevices.first(where: { $0.id == audio.currentDeviceID })?.name ?? "Output"
    }
}

/// Where the media is playing. When more than one player has media, it opens a
/// list to choose which one Now Playing controls.
private struct SourceLabel: View {
    @ObservedObject var media: MediaRemoteService
    let source: String
    let palette: MediaArtworkPalette
    @State private var showsPicker = false

    private var otherSources: Int { max(media.mediaSources.count - 1, 0) }
    private var isSwitchable: Bool { otherSources > 0 || media.pinnedSourceID != nil }

    var body: some View {
        let label = HStack(spacing: 6) {
            Circle()
                .fill(palette.primary.color)
                .frame(width: 6, height: 6)
                .shadow(color: palette.primary.color, radius: 3)
            Text(source.uppercased())
                .font(.notch(size: 10, weight: .bold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(palette.primary.color)
                .lineLimit(1)
                .fixedSize()
            if isSwitchable {
                if media.pinnedSourceID != nil {
                    Image(systemName: "pin.fill")
                        .font(.notch(size: 8, weight: .bold))
                        .foregroundStyle(palette.primary.color)
                }
                if otherSources > 0 {
                    Text("+\(otherSources)")
                        .font(.notch(size: 10, weight: .bold, design: .rounded))
                        .fixedSize()
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(Capsule().fill(palette.primary.color))
                }
                Image(systemName: "chevron.down")
                    .font(.notch(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
            }
        }

        if isSwitchable {
            Button { showsPicker.toggle() } label: {
                label
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(showsPicker ? 0.12 : 0.06)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Choose which player to control")
            .accessibilityLabel("Playing in \(source). \(otherSources) other players. Choose which to control")
            .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
                SourcePickerList(media: media) { showsPicker = false }
            }
            .onDisappear { showsPicker = false }
        } else {
            label
        }
    }
}

private struct SourcePickerList: View {
    @ObservedObject var media: MediaRemoteService
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Control")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 2)

            ForEach(media.mediaSources) { option in
                row(
                    icon: option.isPlaying ? "play.fill" : "pause.fill",
                    title: option.site,
                    subtitle: option.title,
                    isSelected: option.id == media.currentSourceID
                ) {
                    media.selectSource(option.id)
                    dismiss()
                }
            }

            Divider().padding(.vertical, 4)

            row(
                icon: "arrow.triangle.2.circlepath",
                title: "Follow what’s playing",
                subtitle: "Switch automatically",
                isSelected: media.pinnedSourceID == nil
            ) {
                media.selectSource(nil)
                dismiss()
            }
            .padding(.bottom, 6)
        }
        .frame(width: 290)
        .onAppear { media.refreshSourceList(force: true) }
    }

    private func row(icon: String, title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Volume of just the playing player (Spotify or the browser tab), separate
/// from the Mac's volume. The speaker button mutes and restores it.
private struct SourceVolumeControl: View {
    @ObservedObject var media: MediaRemoteService
    let palette: MediaArtworkPalette
    /// Round speaker button (matching the output button) that opens the slider.
    var compact = false
    @State private var restoreLevel: Double = 0.6
    @State private var showsSlider = false

    private var playerName: String { media.appName ?? "this player" }
    private var level: Double { media.sourceVolume ?? 0 }

    var body: some View {
        Group {
            if !compact {
                HStack(spacing: 6) {
                    muteButton
                    slider.frame(width: 78)
                }
            } else {
                Button { showsSlider.toggle() } label: {
                    Image(systemName: symbol(for: level))
                        .font(.notch(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(showsSlider ? 0.14 : 0.08)))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help("\(playerName) volume")
                .accessibilityLabel("\(playerName) volume, \(Int((level * 100).rounded())) percent")
                .popover(isPresented: $showsSlider, arrowEdge: .bottom) {
                    HStack(spacing: 8) {
                        muteButton
                        slider.frame(width: 150)
                        Text("\(Int((level * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .frame(width: 34, alignment: .trailing)
                    }
                    .padding(10)
                }
            }
        }
        .help("Volume for \(playerName) only; your Mac's volume doesn't change")
        .onDisappear { showsSlider = false }
    }

    private var muteButton: some View {
        Button {
            if level > 0.001 {
                restoreLevel = level
                media.setSourceVolume(0)
            } else {
                media.setSourceVolume(max(restoreLevel, 0.1))
            }
        } label: {
            Image(systemName: symbol(for: level))
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                .frame(width: 16)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(level > 0.001 ? "Mute \(playerName)" : "Unmute \(playerName)")
        .accessibilityLabel(level > 0.001 ? "Mute \(playerName)" : "Unmute \(playerName)")
    }

    private var slider: some View {
        Slider(
            value: Binding(get: { media.sourceVolume ?? 0 }, set: { media.setSourceVolume($0) }),
            in: 0...1
        )
        .controlSize(.mini)
        .tint(palette.primary.color)
        .accessibilityLabel("\(playerName) volume")
        .accessibilityValue("\(Int((level * 100).rounded())) percent")
    }

    private func symbol(for level: Double) -> String {
        switch level {
        case ..<0.001: return "speaker.slash.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

private struct NowPlayingEmptyState: View {
    let hint: String?
    @Environment(\.notchAccent) private var accent

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.45), accent.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "music.note")
                    .font(.notch(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 84, height: 84)
            .shadow(color: accent.opacity(0.45), radius: 20)

            VStack(alignment: .leading, spacing: 5) {
                Text("Nothing playing")
                    .font(.notch(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                Text(hint ?? "Play something in Spotify or a browser tab (YouTube, YouTube Music, SoundCloud…) and it will show up here.")
                    .font(.notch(size: 12))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.65)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lyrics

private struct MusicLyricsPanel: View {
    @ObservedObject var media: MediaRemoteService
    @ObservedObject var lookup: LyricsLookup
    let palette: MediaArtworkPalette

    private var activeLineIndex: Int? {
        var activeIndex: Int?
        for index in lookup.lines.indices {
            guard let timestamp = lookup.lines[index].timestamp else { continue }
            if timestamp <= media.playbackPosition {
                activeIndex = index
            } else {
                break
            }
        }
        return activeIndex
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("LYRICS")
                    .font(.notch(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                Spacer()
                if lookup.hasSynchronizedLyrics {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(palette.primary.color)
                            .frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.notch(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.8)
                    }
                    .foregroundStyle(palette.primary.color)
                }
            }

            if lookup.isLoading {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Finding lyrics…")
                        .font(.notch(size: 11))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.55)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(lookup.lines) { line in
                                if let timestamp = line.timestamp {
                                    Button {
                                        media.seek(to: timestamp)
                                    } label: {
                                        lyricText(line)
                                    }
                                    .buttonStyle(.plain)
                                    .contentShape(Rectangle())
                                    .help("Play from \(formatPlaybackTime(timestamp))")
                                    .id(line.id)
                                } else {
                                    lyricText(line)
                                        .id(line.id)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                    // Fade lines in and out at the edges instead of hard clipping.
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.85),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: activeLineIndex) { newIndex in
                        guard let newIndex else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }

    private func lyricText(_ line: LyricLine) -> some View {
        let isActive = line.id == activeLineIndex
        return Text(line.text)
            .font(.notch(size: isActive ? 13 : 12, weight: isActive ? .bold : .medium))
            .foregroundStyle(isActive ? palette.primary.color : .white.opacity(notchTextOpacity(activeLineIndex == nil ? 0.75 : 0.45)))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.25), value: isActive)
    }
}

/// Int(Double) traps on NaN, infinity and out-of-range values, so clamp first.
func safeSeconds(_ time: TimeInterval) -> Int {
    guard time.isFinite else { return 0 }
    return Int(min(max(time, 0), 359_999).rounded(.down))
}

func formatPlaybackTime(_ time: TimeInterval) -> String {
    let seconds = safeSeconds(time)
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

private struct LyricsResponse: Decodable {
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let plainLyrics: String?
    let syncedLyrics: String?
    let instrumental: Bool?
}

private struct LyricLine: Identifiable {
    let id: Int
    let timestamp: TimeInterval?
    let text: String
}

@MainActor
private final class LyricsLookup: ObservableObject {
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasSynchronizedLyrics = false
    @Published private(set) var message = "Play a song to see its lyrics."

    private var lastLookupKey: String?
    private var requestGeneration = 0

    func fetchLyrics(title: String?, artist: String?, album: String?, duration: TimeInterval) async {
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let durationSeconds = safeSeconds(duration.rounded())
        let key = [cleanTitle, cleanArtist, cleanAlbum, String(durationSeconds)].joined(separator: "|")
        guard key != lastLookupKey else { return }
        lastLookupKey = key
        requestGeneration += 1
        let generation = requestGeneration
        lines = []
        hasSynchronizedLyrics = false

        guard !cleanTitle.isEmpty, !cleanArtist.isEmpty else {
            message = cleanTitle.isEmpty ? "Play a song to see its lyrics." : "Artist information is unavailable."
            isLoading = false
            return
        }

        guard var components = URLComponents(string: "https://lrclib.net/api/get") else {
            message = "Lyrics are unavailable right now."
            isLoading = false
            return
        }
        var queryItems = [
            URLQueryItem(name: "track_name", value: cleanTitle),
            URLQueryItem(name: "artist_name", value: cleanArtist)
        ]
        if !cleanAlbum.isEmpty {
            queryItems.append(URLQueryItem(name: "album_name", value: cleanAlbum))
        }
        if (1...3600).contains(durationSeconds) {
            queryItems.append(URLQueryItem(name: "duration", value: String(durationSeconds)))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            message = "Lyrics are unavailable right now."
            isLoading = false
            return
        }

        isLoading = true
        message = "Finding lyrics…"
        defer {
            if generation == requestGeneration { isLoading = false }
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("MacNotch/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard generation == requestGeneration, !Task.isCancelled else { return }
            guard let httpResponse = response as? HTTPURLResponse else {
                message = "Lyrics are unavailable right now."
                return
            }
            let record: LyricsResponse
            if httpResponse.statusCode == 200 {
                record = try JSONDecoder().decode(LyricsResponse.self, from: data)
            } else if httpResponse.statusCode == 404 {
                // The exact endpoint requires the supplied duration to match
                // closely. Browser metadata is sometimes inaccurate, so retry
                // by title and artist before reporting that lyrics are missing.
                // Don't include the reported album here: streaming metadata can
                // identify a single as belonging to a compilation, which would
                // otherwise filter out a valid title/artist match.
                var results = try await Self.searchRecords(trackName: cleanTitle, artistName: cleanArtist)
                guard generation == requestGeneration, !Task.isCancelled else { return }
                var match = Self.bestSearchMatch(
                    results,
                    title: cleanTitle,
                    artist: cleanArtist,
                    album: cleanAlbum,
                    duration: duration
                )

                // If the player's artist metadata differs from LRCLIB, retry
                // by title alone and choose the closest artist/duration match.
                if match == nil {
                    results = try await Self.searchRecords(trackName: cleanTitle, artistName: nil)
                    guard generation == requestGeneration, !Task.isCancelled else { return }
                    match = Self.bestSearchMatch(
                        results,
                        title: cleanTitle,
                        artist: cleanArtist,
                        album: cleanAlbum,
                        duration: duration
                    )
                }
                guard let match else {
                    message = "No lyrics found for this song."
                    return
                }
                record = match
            } else {
                message = "Lyrics are unavailable right now."
                return
            }

            let synced = Self.parseSyncedLyrics(record.syncedLyrics ?? "")
            if !synced.isEmpty {
                lines = synced
                hasSynchronizedLyrics = true
            } else if let plainLyrics = record.plainLyrics {
                lines = plainLyrics
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .enumerated()
                    .map { LyricLine(id: $0.offset, timestamp: nil, text: $0.element) }
            }

            if lines.isEmpty {
                message = record.instrumental == true ? "This track is instrumental." : "No lyrics found for this song."
            } else {
                message = ""
            }
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            message = "Lyrics are unavailable right now."
        }
    }

    private static func bestSearchMatch(
        _ results: [LyricsResponse],
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval
    ) -> LyricsResponse? {
        let normalizedTitle = normalize(title)
        let normalizedArtist = normalize(artist)
        let normalizedAlbum = normalize(album)
        let exactMatches = results.filter { result in
            let resultTitle = normalize(result.trackName ?? "")
            let resultArtist = normalize(result.artistName ?? "")
            let artistMatches = !resultArtist.isEmpty && !normalizedArtist.isEmpty && (
                resultArtist == normalizedArtist ||
                resultArtist.contains(normalizedArtist) ||
                normalizedArtist.contains(resultArtist)
            )
            return resultTitle == normalizedTitle && artistMatches
        }
        return exactMatches.sorted { lhs, rhs in
            let lhsAlbumMatch = !normalizedAlbum.isEmpty && normalize(lhs.albumName ?? "") == normalizedAlbum
            let rhsAlbumMatch = !normalizedAlbum.isEmpty && normalize(rhs.albumName ?? "") == normalizedAlbum
            if lhsAlbumMatch != rhsAlbumMatch { return lhsAlbumMatch }
            let lhsDurationDifference = abs((lhs.duration ?? duration) - duration)
            let rhsDurationDifference = abs((rhs.duration ?? duration) - duration)
            return lhsDurationDifference < rhsDurationDifference
        }.first
    }

    private static func searchRecords(trackName: String, artistName: String?) async throws -> [LyricsResponse] {
        guard var components = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        var queryItems = [URLQueryItem(name: "track_name", value: trackName)]
        if let artistName, !artistName.isEmpty {
            queryItems.append(URLQueryItem(name: "artist_name", value: artistName))
        }
        components.queryItems = queryItems
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("MacNotch/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([LyricsResponse].self, from: data)
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func parseSyncedLyrics(_ source: String) -> [LyricLine] {
        guard let timestampPattern = try? NSRegularExpression(
            pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#
        ) else { return [] }

        var parsed: [LyricLine] = []
        for sourceLine in source.components(separatedBy: .newlines) {
            let range = NSRange(sourceLine.startIndex..., in: sourceLine)
            let matches = timestampPattern.matches(in: sourceLine, range: range)
            guard !matches.isEmpty else { continue }
            let text = timestampPattern
                .stringByReplacingMatches(in: sourceLine, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            for match in matches {
                guard let minutesRange = Range(match.range(at: 1), in: sourceLine),
                      let secondsRange = Range(match.range(at: 2), in: sourceLine),
                      let minutes = Double(sourceLine[minutesRange]),
                      let seconds = Double(sourceLine[secondsRange]) else { continue }
                let fraction: Double
                if let fractionRange = Range(match.range(at: 3), in: sourceLine) {
                    fraction = Double("0.\(sourceLine[fractionRange])") ?? 0
                } else {
                    fraction = 0
                }
                parsed.append(LyricLine(
                    id: parsed.count,
                    timestamp: minutes * 60 + seconds + fraction,
                    text: text
                ))
            }
        }
        return parsed
            .sorted { ($0.timestamp ?? 0) < ($1.timestamp ?? 0) }
            .enumerated()
            .map { index, line in
                LyricLine(id: index, timestamp: line.timestamp, text: line.text)
            }
    }
}

// MARK: - Artwork

struct ArtworkView: View {
    let image: NSImage?
    var palette: MediaArtworkPalette = .fallback
    var size: CGFloat = 116

    var body: some View {
        Group {
            if let img = image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(
                    colors: [palette.primary.color.opacity(0.6), palette.secondary.color.opacity(0.25)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "music.note")
                        .font(.notch(size: 34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
        )
        // Coloured glow from the artwork's own palette.
        .shadow(color: palette.primary.color.opacity(0.5), radius: 22, y: 6)
        .accessibilityLabel("Album artwork")
    }
}

// MARK: - Scrubber

struct ScrubberView: View {
    let position: TimeInterval
    let duration: TimeInterval
    var palette: MediaArtworkPalette = .fallback
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging = false
    @State private var isHovered = false
    @State private var dragPos: TimeInterval = 0

    private var progress: Double {
        guard duration > 0, duration.isFinite else { return 0 }
        let value = (isDragging ? dragPos : position) / duration
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let barHeight: CGFloat = (isHovered || isDragging) ? 7 : 5
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: barHeight)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [palette.secondary.color, palette.primary.color],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(width * progress, barHeight), height: barHeight)
                        .shadow(color: palette.primary.color.opacity(0.6), radius: 6)
                    if isHovered || isDragging {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 13, height: 13)
                            .shadow(color: .black.opacity(0.35), radius: 3)
                            .offset(x: min(max(width * progress - 6.5, 0), max(width - 13, 0)))
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            isDragging = true
                            let x = min(max(value.location.x, 0), width)
                            dragPos = x / width * duration
                        }
                        .onEnded { _ in
                            let target = dragPos
                            isDragging = false
                            onSeek(target)
                        }
                )
            }
            .frame(height: 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(formatTime(position)) of \(formatTime(duration))")
            .accessibilityHint("Swipe up or down to skip 10 seconds")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onSeek(min(position + 10, duration))
                case .decrement: onSeek(max(position - 10, 0))
                @unknown default: break
                }
            }

            HStack {
                Text(formatTime(isDragging ? dragPos : position))
                Spacer()
                Text("-" + formatTime(max(0, duration - (isDragging ? dragPos : position))))
            }
            .font(.notch(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(notchTextOpacity(0.55)))
        }
    }

    private func formatTime(_ t: TimeInterval) -> String {
        formatPlaybackTime(t)
    }
}

// MARK: - Playback Controls

struct PlaybackControlsView: View {
    @ObservedObject var media: MediaRemoteService
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 10 : 18) {
            Button { media.prevTrack() } label: {
                Image(systemName: "backward.fill")
                    .font(.notch(size: 18))
                    .frame(width: compact ? 30 : 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .foregroundStyle(.white)
            .accessibilityLabel("Previous track")

            Button { media.togglePlayPause() } label: {
                Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                    .font(.notch(size: 20, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Color.white))
                    .shadow(color: media.artworkPalette.primary.color.opacity(0.55), radius: 12)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(media.isPlaying ? "Pause" : "Play")

            Button { media.nextTrack() } label: {
                Image(systemName: "forward.fill")
                    .font(.notch(size: 18))
                    .frame(width: compact ? 30 : 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .foregroundStyle(.white)
            .accessibilityLabel("Next track")
        }
    }
}

/// Shrinks slightly while pressed, so controls feel physical.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Audio Output Picker

struct AudioOutputPickerView: View {
    @ObservedObject var audio: AudioService

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Audio Output")
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 8)

            ForEach(audio.outputDevices) { device in
                Button {
                    audio.setDefaultOutput(deviceID: device.id)
                } label: {
                    HStack {
                        Image(systemName: "checkmark")
                            .opacity(audio.currentDeviceID == device.id ? 1 : 0)
                            .frame(width: 16)
                        Text(device.name)
                            .font(.notch(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 8)
        .frame(minWidth: 200)
    }
}
