// MusicView.swift
// Now Playing panel: artwork, track info, progress, playback controls, output picker.

import SwiftUI
import Foundation

struct MusicView: View {
    @StateObject private var media = MediaRemoteService.shared
    @StateObject private var audio = AudioService.shared
    @State private var showOutputPicker = false

    var body: some View {
        HStack(spacing: 14) {
            // Artwork
            Button {
                media.openCurrentMedia()
            } label: {
                ArtworkView(image: media.artwork)
            }
            .buttonStyle(.plain)
            .help("Open the playing song or video")
            .accessibilityLabel(media.trackTitle.map { "Open \($0)" } ?? "Album artwork")
            .accessibilityHint("Shows the player that is playing this song")

            // Track info + controls
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(media.trackTitle ?? "Not Playing")
                        .font(.notch(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let artist = media.artistName {
                        Text(artist)
                            .font(.notch(size: 12))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                            .lineLimit(1)
                    }
                }

                // Scrubber
                if media.trackDuration > 0 {
                    ScrubberView(
                        position: media.playbackPosition,
                        duration: media.trackDuration
                    ) { pos in
                        media.seek(to: pos)
                    }
                    .id(media.trackGeneration)
                }

                // Playback controls
                PlaybackControlsView(media: media)

                // Audio output
                Button {
                    showOutputPicker.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "airplayaudio")
                        Text(currentDeviceName)
                            .font(.notch(size: 11))
                    }
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showOutputPicker) {
                    AudioOutputPickerView(audio: audio)
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 168)

            MusicLyricsPanel(media: media)
                .frame(width: 210)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { media.setInteractive(true) }
        .onDisappear {
            // Close the popover before its anchor view goes away when the notch collapses.
            showOutputPicker = false
            media.setInteractive(false)
        }
        .accessibilityElement(children: .contain)
    }

    private var currentDeviceName: String {
        audio.outputDevices.first(where: { $0.id == audio.currentDeviceID })?.name ?? "Output"
    }
}

// MARK: - Lyrics

private struct MusicLyricsPanel: View {
    @ObservedObject var media: MediaRemoteService
    @StateObject private var lookup = LyricsLookup()

    private var lookupKey: String {
        [
            media.trackTitle ?? "",
            media.artistName ?? "",
            media.albumTitle ?? "",
            String(safeSeconds(media.trackDuration))
        ].joined(separator: "|")
    }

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
                Image(systemName: "quote.opening")
                    .font(.notch(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.65)))
                Text("LYRICS")
                    .font(.notch(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.68)))
                Spacer()
                if lookup.hasSynchronizedLyrics {
                    Circle()
                        .fill(Color.green.opacity(0.9))
                        .frame(width: 5, height: 5)
                    Text("LIVE")
                        .font(.notch(size: 8, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.green.opacity(0.9))
                } else {
                    Text("LRCLIB")
                        .font(.notch(size: 8, weight: .medium))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.32)))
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
            } else if lookup.lines.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Image(systemName: "text.quote")
                        .font(.notch(size: 16))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.35)))
                    Text(lookup.message)
                        .font(.notch(size: 11))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.55)))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("LYRICS VIA LRCLIB")
                        .font(.notch(size: 8, weight: .medium))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.32)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 11) {
                            ForEach(lookup.lines) { line in
                                if let timestamp = line.timestamp {
                                    Button {
                                        media.seek(to: timestamp)
                                    } label: {
                                        lyricText(line)
                                    }
                                    .buttonStyle(.plain)
                                    .contentShape(Rectangle())
                                    .help("Play from \(formatTime(timestamp))")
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
                    .onChange(of: activeLineIndex) { newIndex in
                        guard let newIndex else { return }
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: lookupKey) {
            await lookup.fetchLyrics(
                title: media.trackTitle,
                artist: media.artistName,
                album: media.albumTitle,
                duration: media.trackDuration
            )
        }
    }

    private func lineColor(for line: LyricLine) -> Color {
        guard let activeLineIndex else { return .white.opacity(0.72) }
        return line.id == activeLineIndex ? .white : .white.opacity(0.42)
    }

    private func lyricText(_ line: LyricLine) -> some View {
        Text(line.text)
            .font(.notch(size: 12, weight: line.id == activeLineIndex ? .semibold : .medium))
            .foregroundStyle(lineColor(for: line))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formatTime(_ time: TimeInterval) -> String {
        formatPlaybackTime(time)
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

    var body: some View {
        Group {
            if let img = image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.1))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.notch(size: 28))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                    }
            }
        }
        .frame(width: 80, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityLabel("Album artwork")
    }
}

// MARK: - Scrubber

struct ScrubberView: View {
    let position: TimeInterval
    let duration: TimeInterval
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging = false
    @State private var dragPos: TimeInterval = 0

    private var progress: Double {
        guard duration > 0, duration.isFinite else { return 0 }
        let value = (isDragging ? dragPos : position) / duration
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.2))
                        .frame(height: 4)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: width * progress, height: 4)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                        .offset(x: min(max(width * progress - 5, 0), max(width - 10, 0)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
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
            .font(.notch(size: 9, design: .monospaced))
            .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
        }
        .accessibilityLabel("Playback position")
    }

    private func formatTime(_ t: TimeInterval) -> String {
        formatPlaybackTime(t)
    }
}

// MARK: - Playback Controls

struct PlaybackControlsView: View {
    @ObservedObject var media: MediaRemoteService

    var body: some View {
        HStack(spacing: 20) {
            Spacer()
            Button { media.prevTrack() } label: {
                Image(systemName: "backward.fill")
                    .font(.notch(size: 18))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Previous track")

            Button { media.togglePlayPause() } label: {
                Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                    .font(.notch(size: 22))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel(media.isPlaying ? "Pause" : "Play")

            Button { media.nextTrack() } label: {
                Image(systemName: "forward.fill")
                    .font(.notch(size: 18))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Next track")
            Spacer()
        }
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
