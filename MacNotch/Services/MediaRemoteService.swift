// MediaRemoteService.swift
// Now Playing info for Spotify and browser media sessions.
// Browser access uses Apple Events and requires browser JavaScript automation to be enabled.

import Foundation
import MediaPlayer
import AppKit
import Combine

struct MediaArtworkColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double
}

struct MediaArtworkPalette: Equatable {
    let primary: MediaArtworkColor
    let secondary: MediaArtworkColor

    static let fallback = MediaArtworkPalette(
        primary: MediaArtworkColor(red: 0.48, green: 0.86, blue: 0.83),
        secondary: MediaArtworkColor(red: 0.72, green: 0.70, blue: 0.98)
    )
}

private struct ArtworkHueBucket {
    var count = 0
    var red = 0.0
    var green = 0.0
    var blue = 0.0
}

private func extractArtworkPalette(from data: Data) -> MediaArtworkPalette? {
    guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
        return nil
    }

    var buckets = Array(repeating: ArtworkHueBucket(), count: 12)
    let stepX = max(1, bitmap.pixelsWide / 24)
    let stepY = max(1, bitmap.pixelsHigh / 24)
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: stepY) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: stepX) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            var brightness: CGFloat = 0
            var alpha: CGFloat = 0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            guard alpha > 0.5, saturation > 0.18, brightness > 0.12, brightness < 0.96 else { continue }

            let index = min(11, Int(hue * 12))
            buckets[index].count += 1
            buckets[index].red += Double(color.redComponent)
            buckets[index].green += Double(color.greenComponent)
            buckets[index].blue += Double(color.blueComponent)
        }
    }

    guard let primaryIndex = buckets.indices.max(by: { buckets[$0].count < buckets[$1].count }),
          buckets[primaryIndex].count > 0 else { return nil }

    let secondaryIndex = buckets.indices
        .filter { index in
            let distance = abs(index - primaryIndex)
            return buckets[index].count > 0 && min(distance, 12 - distance) >= 2
        }
        .max(by: { buckets[$0].count < buckets[$1].count })

    func vibrantColor(from bucket: ArtworkHueBucket) -> MediaArtworkColor {
        let count = Double(bucket.count)
        let average = NSColor(
            red: CGFloat(bucket.red / count),
            green: CGFloat(bucket.green / count),
            blue: CGFloat(bucket.blue / count),
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let vibrant = NSColor(
            hue: hue,
            saturation: max(0.58, saturation),
            brightness: max(0.82, brightness),
            alpha: 1
        ).usingColorSpace(.deviceRGB) ?? average
        return MediaArtworkColor(
            red: Double(vibrant.redComponent),
            green: Double(vibrant.greenComponent),
            blue: Double(vibrant.blueComponent)
        )
    }

    let primary = vibrantColor(from: buckets[primaryIndex])
    let secondary = secondaryIndex.map { vibrantColor(from: buckets[$0]) }
        ?? MediaArtworkColor(
            red: min(1, primary.red * 0.72 + 0.28),
            green: min(1, primary.green * 0.72 + 0.28),
            blue: min(1, primary.blue * 0.72 + 0.28)
        )
    return MediaArtworkPalette(primary: primary, secondary: secondary)
}

/// NSAppleScript is not thread-safe. Running scripts on several threads at once
/// (media polling, background tab scans and call detection used to) crashes inside
/// the AppleScript component, so every script in the app runs on this one serial queue.
let appleScriptQueue = DispatchQueue(label: "MacNotch.appleScript", qos: .utility)
private let browserAutomationQueue = appleScriptQueue
private let backgroundBrowserAutomationQueue = appleScriptQueue

/// Compiling the media scripts (which embed a large JavaScript payload) costs far more
/// than running them, so compiled scripts are reused. Only touched on `appleScriptQueue`.
private var compiledAppleScripts: [String: NSAppleScript] = [:]
/// Scripts that failed to compile (for example ones addressed to a Chrome web-app
/// shim, which has no scripting dictionary). Remembered so they aren't recompiled
/// on every poll.
private var uncompilableAppleScripts: Set<String> = []
private let compiledAppleScriptLimit = 32

private func compiledAppleScript(_ source: String) -> NSAppleScript? {
    if let cached = compiledAppleScripts[source] { return cached }
    guard !uncompilableAppleScripts.contains(source) else { return nil }
    guard let script = NSAppleScript(source: source) else { return nil }
    var error: NSDictionary?
    guard script.compileAndReturnError(&error) else {
        if uncompilableAppleScripts.count >= compiledAppleScriptLimit {
            uncompilableAppleScripts.removeAll(keepingCapacity: true)
        }
        uncompilableAppleScripts.insert(source)
        return nil
    }
    if compiledAppleScripts.count >= compiledAppleScriptLimit {
        compiledAppleScripts.removeAll(keepingCapacity: true)
    }
    compiledAppleScripts[source] = script
    return script
}

/// Media positions come from web pages and AppleScript; drop NaN, infinity and
/// absurd values so views never convert them to Int (which traps).
private func sanitizedTime(_ value: Double?, allowZero: Bool = true) -> Double? {
    guard let value, value.isFinite, value < 360_000 else { return nil }
    return allowZero ? (value >= 0 ? value : nil) : (value > 0 ? value : nil)
}
private let youtubeMusicAppBundleIdentifier = "com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod"
private let spotifyBundleIdentifier = "com.spotify.client"
private let appleMusicBundleIdentifier = "com.apple.Music"

private func preferredOpenApplicationBundleIdentifier(for url: URL) -> String? {
    let host = url.host?.lowercased() ?? ""
    let candidate: String?
    if host == "music.youtube.com" || host.hasSuffix(".music.youtube.com") {
        candidate = youtubeMusicAppBundleIdentifier
    } else if host == "open.spotify.com" || host.hasSuffix(".spotify.com") {
        candidate = spotifyBundleIdentifier
    } else if host == "music.apple.com" || host.hasSuffix(".music.apple.com") {
        candidate = appleMusicBundleIdentifier
    } else {
        candidate = nil
    }
    guard let candidate,
          !NSRunningApplication.runningApplications(withBundleIdentifier: candidate).isEmpty else { return nil }
    return candidate
}

@discardableResult
private func open(_ url: URL, inRunningApplicationWithBundleIdentifier bundleIdentifier: String) -> Bool {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first,
          let applicationURL = app.bundleURL else { return false }
    app.activate(options: [.activateAllWindows])
    NSWorkspace.shared.open(
        [url],
        withApplicationAt: applicationURL,
        configuration: NSWorkspace.OpenConfiguration(),
        completionHandler: { _, _ in }
    )
    return true
}

private struct MediaSnapshot: Decodable {
    let url: String?
    let site: String
    let title: String
    let artist: String?
    let album: String?
    let artwork: String?
    let isPlaying: Bool
    let position: Double?
    let duration: Double?
    /// Player volume, 0...1, when the source reports it.
    var volume: Double? = nil
    var browserBundleIdentifier: String? = nil
    /// "windowID:tabID" (Chromium) or "windowID:tabIndex" (Safari) of the tab
    /// the snapshot came from, so commands can address it directly.
    var location: String? = nil
}

/// A player the user can choose to control in Now Playing.
struct MediaSourceOption: Identifiable, Equatable {
    let id: String
    let site: String
    let title: String
    let isPlaying: Bool
}

private func sourceID(for snapshot: MediaSnapshot) -> String {
    guard snapshot.url != nil else { return "spotify" }
    return "\(snapshot.browserBundleIdentifier ?? "browser")#\(snapshot.location ?? snapshot.url ?? "")"
}

private struct MediaQueryOutcome {
    let snapshot: MediaSnapshot?
    let browserError: String?
}

private struct BrowserTarget {
    let applicationTarget: String
    let terminologyApplication: String
    let isSafari: Bool
    let bundleIdentifier: String
}

private struct PendingTrackProgress {
    let title: String
    let previousDuration: TimeInterval
}

private enum BrowserMediaCommand: String {
    case play, pause, toggle, next, previous, seek, volume
}

/// Read the standard Media Session API and HTML media elements. This covers
/// streaming sites without a separate adapter for each brand.
private let browserMediaSnapshotJavaScript = #"""
(function(){
    try {
    var session = navigator.mediaSession;
    var metadata = session && session.metadata;
    var host = location.hostname.toLowerCase().replace(/^www\./, '');
    var sessionState = session && session.playbackState ? session.playbackState : 'none';
    var queryDeep = function(selector, root){
        root = root || document;
        var matches = [];
        var visit = function(current){
            if (current.shadowRoot) visit(current.shadowRoot);
            if (!current.querySelectorAll) return;
            var nodes = Array.from(current.querySelectorAll('*'));
            matches = matches.concat(Array.from(current.querySelectorAll(selector)));
            nodes.forEach(function(node){ if (node.shadowRoot) visit(node); });
        };
        visit(root);
        return matches;
    };
    var mediaElements = Array.from(document.querySelectorAll('audio,video'));
    if (host === 'youtube.com' || host.endsWith('.youtube.com')) {
        var youtubeVideo = document.querySelector(
            '#movie_player video, video.html5-main-video, ytd-player video'
        );
        if (youtubeVideo && mediaElements.indexOf(youtubeVideo) === -1) {
            mediaElements.unshift(youtubeVideo);
        }
    }
    // Streaming sites usually expose audio/video in the document and publish
    // Media Session metadata. Do not recursively walk every shadow tree here:
    // YouTube pages are large, and this script runs once per polling cycle.
    // Silent or short looping media (muted autoplay previews, game thumbnails,
    // ad clips) is not "now playing". Only known streaming sites and pages
    // that publish Media Session metadata get the benefit of the doubt.
    var trustedSite = /(^|\.)(youtube\.com|spotify\.com|music\.apple\.com|podcasts\.apple\.com|soundcloud\.com|deezer\.com|tidal\.com|amazon\.[a-z.]+|netflix\.com|disneyplus\.com|primevideo\.com|twitch\.tv|vimeo\.com|bandcamp\.com|mixcloud\.com)$/.test(host);
    var publishesMetadata = !!(metadata && (metadata.title || metadata.artist));
    var elements = mediaElements.filter(function(media){
        if (media.ended) return false;
        if (youtubeVideo && media === youtubeVideo) return true;
        if (media.muted || media.volume === 0) return false;
        if (trustedSite || publishesMetadata) return true;
        var length = media.duration;
        return !Number.isFinite(length) || length >= 30;
    });
    var active = elements.find(function(media){ return !media.paused; })
        || elements.find(function(media){ return media.currentTime > 0; })
        || null;
    var hasMetadata = metadata && (metadata.title || metadata.artist || metadata.album);

    var brands = [
        ['music.youtube.com', 'YouTube Music'], ['youtube.com', 'YouTube'],
        ['open.spotify.com', 'Spotify'], ['spotify.com', 'Spotify'],
        ['music.apple.com', 'Apple Music'], ['podcasts.apple.com', 'Apple Podcasts'],
        ['soundcloud.com', 'SoundCloud'], ['deezer.com', 'Deezer'], ['tidal.com', 'TIDAL'],
        ['music.amazon.com', 'Amazon Music'], ['amazon.com', 'Amazon Video'],
        ['netflix.com', 'Netflix'], ['disneyplus.com', 'Disney+'],
        ['primevideo.com', 'Prime Video'], ['twitch.tv', 'Twitch'],
        ['vimeo.com', 'Vimeo'], ['bandcamp.com', 'Bandcamp'], ['mixcloud.com', 'Mixcloud']
    ];
    var brand = brands.find(function(item){ return host === item[0] || host.endsWith('.' + item[0]); });
    if (!brand && host.indexOf('music.amazon.') === 0) brand = ['music.amazon.', 'Amazon Music'];
    var parts = host.split('.');
    var commonCountrySuffixes = ['co', 'com', 'org', 'net', 'gov', 'ac', 'edu'];
    var hasCountrySuffix = parts.length >= 3 && parts[parts.length - 1].length === 2
        && commonCountrySuffixes.indexOf(parts[parts.length - 2]) !== -1;
    var suffixLength = hasCountrySuffix ? 3 : 2;
    var site = brand ? brand[1] : parts.slice(-suffixLength).join('.');
    var metaContent = function(selector){
        var node = document.querySelector(selector);
        return node ? (node.content || node.getAttribute('content') || '') : '';
    };
    var pageTitle = metaContent('meta[property="og:title"]') || document.title || site;
    // Try the cheap light-DOM lookup first; walking every shadow root of the
    // YouTube Music page on each poll is expensive for the browser.
    var playerBar = host === 'music.youtube.com'
        ? (document.querySelector('ytmusic-player-bar')
            || queryDeep('ytmusic-app-layout ytmusic-player-bar.ytmusic-app')[0]
            || queryDeep('ytmusic-player-bar')[0]
            || null)
        : null;
    var playerText = function(selectors){
        if (!playerBar) return '';
        for (var i = 0; i < selectors.length; i++) {
            var node = queryDeep(selectors[i], playerBar).find(function(item){
                return (item.innerText || item.textContent || '').trim().length > 0;
            });
            if (node) return (node.innerText || node.textContent || '').trim();
        }
        return '';
    };
    var playerTitle = playerText(['.title.ytmusic-player-bar', 'yt-formatted-string.title', '.title']);
    var byline = playerText(['.byline.ytmusic-player-bar', '.byline', 'yt-formatted-string.subtitle'])
        .split(/\s*[·•]\s*/).filter(Boolean);
    var playerButtonLabels = playerBar
        ? queryDeep('button,[role="button"],tp-yt-paper-icon-button', playerBar).map(function(button){
            return [button.getAttribute('aria-label'), button.getAttribute('title'), button.innerText]
                .filter(Boolean).join(' ').toLowerCase();
        })
        : [];
    var youtubeMusicShowsPause = host === 'music.youtube.com'
        && (playerButtonLabels.some(function(label){ return /\bpause\b/.test(label); })
            || queryDeep('.play-pause-button[title="Pause"],.play-pause-button[aria-label*="Pause"]', playerBar || document).length > 0);
    var youtubeMusicHasTrack = host === 'music.youtube.com' && !!playerTitle;
    var youtubeMusicTimeline = null;
    if (youtubeMusicHasTrack && playerBar) {
        var seekSlider = queryDeep('#progress-bar', playerBar)[0] || null;
        var parseTimeValue = function(value){
            var text = String(value || '').trim();
            if (!text) return null;
            var clock = text.match(/(-?\d{1,3}:\d{2}(?::\d{2})?)/);
            if (clock) {
                var components = clock[1].replace(/^-/, '').split(':').map(Number);
                var seconds = components.length === 3
                    ? components[0] * 3600 + components[1] * 60 + components[2]
                    : components[0] * 60 + components[1];
                return clock[1].startsWith('-') ? -seconds : seconds;
            }
            var hours = text.match(/(\d+(?:\.\d+)?)\s*(?:hours?|hrs?)/i);
            var minutes = text.match(/(\d+(?:\.\d+)?)\s*(?:minutes?|mins?)/i);
            var secs = text.match(/(\d+(?:\.\d+)?)\s*(?:seconds?|secs?)/i);
            if (hours || minutes || secs) {
                return (hours ? Number(hours[1]) * 3600 : 0)
                    + (minutes ? Number(minutes[1]) * 60 : 0)
                    + (secs ? Number(secs[1]) : 0);
            }
            return null;
        };
        var valueText = seekSlider ? (seekSlider.getAttribute('aria-valuetext') || '') : '';
        if (seekSlider && !valueText && seekSlider.shadowRoot) {
            var innerSlider = seekSlider.shadowRoot.querySelector('[aria-valuetext],input[type="range"]');
            if (innerSlider) valueText = innerSlider.getAttribute('aria-valuetext') || '';
        }
        if (!valueText && playerBar) {
            var timeNodes = queryDeep('#left-time,#right-time,[id*="time"]', playerBar);
            valueText = timeNodes.map(function(node){ return node.innerText || node.textContent || ''; })
                .filter(Boolean).join(' / ');
        }
        var timeParts = String(valueText || '').split(/\s+of\s+|\s+\/\s+/i);
        if (timeParts.length >= 2) {
            var sliderPosition = parseTimeValue(timeParts[0]);
            var sliderDuration = parseTimeValue(timeParts[1]);
            if (sliderPosition != null && sliderDuration != null && sliderDuration > 0) {
                // Some player bars expose remaining time in the right-hand label.
                if (sliderDuration < 0) sliderDuration = sliderPosition - sliderDuration;
                youtubeMusicTimeline = { position: Math.max(0, sliderPosition), duration: sliderDuration };
            }
        }
        if (!youtubeMusicTimeline && seekSlider) {
            var sliderValue = Number(seekSlider.value);
            var sliderMaximum = Number(seekSlider.max || seekSlider.getAttribute('aria-valuemax'));
            if (Number.isFinite(sliderValue) && Number.isFinite(sliderMaximum) && sliderMaximum > 100) {
                youtubeMusicTimeline = { position: sliderValue, duration: sliderMaximum };
            }
        }
    }
    var youtubePlayerButton = host === 'youtube.com'
        ? document.querySelector('#movie_player .ytp-play-button, .ytp-play-button')
        : null;
    var youtubeButtonLabel = youtubePlayerButton
        ? [youtubePlayerButton.getAttribute('aria-label'), youtubePlayerButton.getAttribute('title')]
            .filter(Boolean).join(' ')
        : '';
    var youtubeHasPlayer = !!youtubePlayerButton && !!document.querySelector('#movie_player');
    var youtubeShowsPause = youtubeHasPlayer && /\bpause\b/i.test(youtubeButtonLabel);
    var youtubePlayerObject = document.querySelector('#movie_player');
    var youtubePlayerState = -1;
    if (host === 'youtube.com' && youtubePlayerObject
        && typeof youtubePlayerObject.getPlayerState === 'function') {
        try { youtubePlayerState = youtubePlayerObject.getPlayerState(); } catch (_) {}
    }
    youtubeHasPlayer = youtubeHasPlayer
        || (host === 'youtube.com' && location.pathname === '/watch');
    if (host === 'music.youtube.com' && !(metadata && metadata.title)) {
        pageTitle = pageTitle.replace(/^YouTube Music\s*[-–|]\s*/i, '')
            .replace(/\s*[|]\s*YouTube Music\s*$/i, '').trim() || pageTitle;
    }
    var title = (metadata && metadata.title) || playerTitle || pageTitle;
    if (!active && !hasMetadata && sessionState !== 'playing' && !youtubeMusicShowsPause
        && !youtubeMusicHasTrack && !youtubeHasPlayer) {
        return 'NO_MEDIA';
    }
    var artist = (metadata && metadata.artist) || byline[0] || metaContent('meta[name="author"]') || '';
    var album = (metadata && metadata.album) || byline[1] || '';
    var artwork = '';
    if (metadata && metadata.artwork && metadata.artwork.length) {
        var images = Array.from(metadata.artwork);
        images.sort(function(a,b){
            var size = function(item){
                var match = (item.sizes || '').match(/(\d+)x(\d+)/);
                return match ? Number(match[1]) * Number(match[2]) : 0;
            };
            return size(a) - size(b);
        });
        artwork = images[images.length - 1].src || '';
    }
    artwork = artwork || metaContent('meta[property="og:image"]')
        || metaContent('meta[name="twitter:image"]') || (active && active.poster) || '';
    if (!artwork && playerBar) {
        var playerImage = queryDeep('#thumbnail img', playerBar)[0]
            || queryDeep('img', playerBar).find(function(image){
            return image.currentSrc || image.src;
        });
        if (playerImage) artwork = playerImage.currentSrc || playerImage.src || '';
    }
    if (artwork) {
        try { artwork = new URL(artwork, location.href).href; } catch (_) { artwork = ''; }
    }
    // Media Session state can lag behind the page's actual player state. When
    // the page exposes audio/video, trust those elements; only fall back to
    // Media Session for players that do not expose a media element.
    var hasMediaElements = elements.length > 0;
    var hasPlayingMediaElement = elements.some(function(media){ return !media.paused; });
    var isPlaying = youtubeHasPlayer && youtubePlayerButton
        ? youtubeShowsPause
        : (youtubePlayerState >= 0
            ? (youtubePlayerState === 1 || youtubePlayerState === 3)
            : (hasMediaElements
                ? hasPlayingMediaElement
                : (sessionState === 'playing' || youtubeMusicShowsPause || youtubeShowsPause)));
    var position = youtubeMusicTimeline
        ? youtubeMusicTimeline.position
        : (active && Number.isFinite(active.currentTime) ? active.currentTime : null);
    var duration = youtubeMusicTimeline
        ? youtubeMusicTimeline.duration
        : (active && Number.isFinite(active.duration) && active.duration > 0 ? active.duration : null);
    if (youtubeHasPlayer && (!Number.isFinite(position) || !Number.isFinite(duration))) {
        try {
            var youtubePlayer = document.querySelector('#movie_player');
            if (!Number.isFinite(position) && typeof youtubePlayer.getCurrentTime === 'function') {
                position = youtubePlayer.getCurrentTime();
            }
            if (!Number.isFinite(duration) && typeof youtubePlayer.getDuration === 'function') {
                duration = youtubePlayer.getDuration();
            }
        } catch (_) {}
    }
    // Prefer the YouTube / YouTube Music player API so its own slider stays in sync.
    var volume = null;
    try {
        var volumePlayer = document.querySelector('#movie_player');
        if (volumePlayer && typeof volumePlayer.getVolume === 'function') {
            var playerMuted = typeof volumePlayer.isMuted === 'function' && volumePlayer.isMuted();
            volume = playerMuted ? 0 : volumePlayer.getVolume() / 100;
        } else if (active) {
            volume = active.muted ? 0 : active.volume;
        }
    } catch (_) {}
    var snapshot = {
        url: location.href, site: site, title: title, artist: artist,
        album: album, artwork: artwork, isPlaying: isPlaying,
        position: position, duration: duration, volume: volume
    };
    return (isPlaying ? 'PLAYING|' : 'PAUSED|') + JSON.stringify(snapshot);
    } catch (error) {
        return 'NO_MEDIA|JS_ERROR:' + String(error && error.message || error);
    }
})()
"""#

/// Must be called on `appleScriptQueue`.
func runAppleScriptDescriptor(_ source: String) -> NSAppleEventDescriptor? {
    guard let appleScript = compiledAppleScript(source) else { return nil }
    var error: NSDictionary?
    let result = appleScript.executeAndReturnError(&error)
    return error == nil ? result : nil
}

/// Must be called on `appleScriptQueue`. Pass `cache: false` for one-off scripts
/// that embed changing values (volume levels, seek positions) so they don't
/// push the long-lived polling scripts out of the compile cache.
private func runAppleScript(_ source: String, includeErrorDetails: Bool = false, cache: Bool = true) -> String? {
    let uncached: NSAppleScript? = cache ? nil : NSAppleScript(source: source)
    guard let appleScript = uncached ?? (cache ? compiledAppleScript(source) : nil) else {
        return includeErrorDetails
            ? "ERROR|compile|The browser automation script could not be compiled."
            : nil
    }
    var error: NSDictionary?
    let result = appleScript.executeAndReturnError(&error)
    guard let error else { return result.stringValue ?? "" }
    guard includeErrorDetails else { return nil }
    let errorNumber = (error[NSAppleScript.errorNumber] as? NSNumber)?.stringValue ?? "unknown"
    let message = error[NSAppleScript.errorMessage] as? String ?? "Apple Events request failed."
    return "ERROR|\(errorNumber)|\(message)"
}

private func escapeAppleScriptString(_ value: String) -> String {
    value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
        // AppleScript compiles "\n" to a linefeed, so the whole JavaScript payload
        // stays one string literal. Joining lines with `& linefeed &` made AppleScript
        // rebuild (and garbage-collect) the string on every single poll.
        .replacingOccurrences(of: "\n", with: "\\n")
}

private func mediaResult(from rawValue: String?) -> MediaSnapshot? {
    guard var value = rawValue else { return nil }
    var location: String?
    if let marker = value.range(of: "\n@", options: .backwards) {
        location = String(value[marker.upperBound...])
        value = String(value[..<marker.lowerBound])
    }
    let json: Substring
    if value.hasPrefix("PLAYING|") {
        json = value.dropFirst("PLAYING|".count)
    } else if value.hasPrefix("PAUSED|") {
        json = value.dropFirst("PAUSED|".count)
    } else {
        return nil
    }
    guard let data = String(json).data(using: .utf8),
          var snapshot = try? JSONDecoder().decode(MediaSnapshot.self, from: data) else { return nil }
    snapshot.location = location
    return snapshot
}

private func runningYouTubeMusicBundleIdentifiers() -> [String] {
    let bundleIdentifiers = NSWorkspace.shared.runningApplications.compactMap { application -> String? in
        guard let bundleIdentifier = application.bundleIdentifier,
              bundleIdentifier.hasPrefix("com.google.Chrome.app.") else { return nil }
        let isKnownYouTubeMusicApp = bundleIdentifier == youtubeMusicAppBundleIdentifier
        let nameMatchesYouTubeMusic = application.localizedName?
            .localizedCaseInsensitiveContains("YouTube Music") == true
        return isKnownYouTubeMusicApp || nameMatchesYouTubeMusic ? bundleIdentifier : nil
    }
    return Array(Set(bundleIdentifiers)).sorted()
}

private func browserTargets() -> [BrowserTarget] {
    // YouTube Music is installed as a Chrome app shim. Query that window
    // directly first, then fall back to the owning browser in case Chrome
    // exposes its media tab only through the main application. PWA bundle IDs
    // can vary by Chrome profile, so discover running YouTube Music shims by name.
    let youtubeMusicBundleIdentifiers = runningYouTubeMusicBundleIdentifiers()
    let youtubeMusicIsRunning = !youtubeMusicBundleIdentifiers.isEmpty
    let youtubeMusicTargets = youtubeMusicBundleIdentifiers.map { bundleIdentifier in
        BrowserTarget(
            applicationTarget: "id \"\(bundleIdentifier)\"",
            terminologyApplication: "Google Chrome",
            isSafari: false,
            bundleIdentifier: bundleIdentifier
        )
    }
    let chromiumBrowsers = [
        ("Google Chrome", "com.google.Chrome"),
        ("Brave Browser", "com.brave.Browser"),
        ("Microsoft Edge", "com.microsoft.edgemac"),
        ("Arc", "company.thebrowser.Browser"),
        ("Vivaldi", "com.vivaldi.Vivaldi"),
        ("Opera", "com.operasoftware.Opera")
    ].map { browser in
        BrowserTarget(
            applicationTarget: "\"\(browser.0)\"",
            terminologyApplication: browser.0,
            isSafari: false,
            bundleIdentifier: browser.1
        )
    }
    let candidates = youtubeMusicTargets + chromiumBrowsers + [
        BrowserTarget(
            applicationTarget: "\"Safari\"",
            terminologyApplication: "Safari",
            isSafari: true,
            bundleIdentifier: "com.apple.Safari"
        )
    ]
    return candidates.filter {
        !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleIdentifier).isEmpty
            || ($0.bundleIdentifier == "com.google.Chrome" && youtubeMusicIsRunning)
    }
}

private func browserQueryScript(for target: BrowserTarget, scanBackgroundTabs: Bool) -> String {
    let javascript = escapeAppleScriptString(browserMediaSnapshotJavaScript)
    // Chrome loses the target and returns `missing value` when `execute` is
    // sent to a tab object stored in an AppleScript variable. Address the tab
    // inline by index instead. Safari requires the tab variable form.
    let javascriptCommand = target.isSafari
        ? "do JavaScript (\"\(javascript)\") in browserTab"
        : "execute tab queryTabIndex of window windowIndex javascript (\"\(javascript)\")"
    let locationExpression = target.isSafari
        ? "((id of browserWindow) as text) & \":\" & ((index of browserTab) as text)"
        : "((id of window windowIndex) as text) & \":\" & ((id of tab queryTabIndex of window windowIndex) as text)"
    let inspectTab = """
    try
        set mediaState to \(javascriptCommand)
        if class of mediaState is text then
            if mediaState starts with "PLAYING|" or mediaState starts with "PAUSED|" then
                try
                    set mediaState to mediaState & linefeed & "@" & \(locationExpression)
                end try
            end if
        end if
        if mediaState starts with "PLAYING|" then
            if playingResult is "" then set playingResult to mediaState
        else if mediaState starts with "PAUSED|" then
            if scanScope is "active" then
                if activePausedResult is "" then
                    set activePausedResult to mediaState
                end if
            else
                if pausedResult is "" then
                    set pausedResult to mediaState
                end if
            end if
        else if scanScope is "active" and mediaState starts with "NO_MEDIA" then
            if noMediaResult is "" then set noMediaResult to "NO_MEDIA"
        else if scanScope is "active" and mediaState is missing value then
            if noMediaResult is "" then set noMediaResult to "NO_MEDIA"
        else if scanScope is "active" and mediaState is "" then
            if noMediaResult is "" then set noMediaResult to "NO_MEDIA"
        end if
    on error errorMessage number errorNumber
        if queryFailure is "" then set queryFailure to (errorNumber as text) & "|" & errorMessage
    end try
    """

    let activeTabTraversal: String
    if target.isSafari {
        activeTabTraversal = """
        repeat with browserWindow in every window
            if playingResult is "" then
                set browserTab to current tab of browserWindow
                set scanScope to "active"
                \(inspectTab)
            end if
        end repeat
        """
    } else {
        // Query visible tabs on the fast path. Background tabs use a separate,
        // slower queue so a stale or unresponsive tab cannot block pause updates.
        activeTabTraversal = """
        repeat with windowIndex from 1 to count of windows
            if playingResult is "" then
                set browserWindow to window windowIndex
                set activeTabIndex to active tab index of browserWindow
                set browserTab to tab activeTabIndex of browserWindow
                set queryTabIndex to activeTabIndex
                set scanScope to "active"
                \(inspectTab)
            end if
        end repeat
        """
    }

    let backgroundTabTraversal: String
    if scanBackgroundTabs {
        if target.isSafari {
            backgroundTabTraversal = """
            if playingResult is "" then
                set scanScope to "background"
                repeat with browserWindow in every window
                    repeat with tabIndex from 1 to count of tabs of browserWindow
                        if playingResult is "" and tabIndex is not (index of current tab of browserWindow) then
                            set browserTab to tab tabIndex of browserWindow
                            set queryTabIndex to tabIndex
                            \(inspectTab)
                        end if
                    end repeat
                end repeat
            end if
            """
        } else {
            backgroundTabTraversal = """
            if playingResult is "" then
                set scanScope to "background"
                repeat with windowIndex from 1 to count of windows
                    set browserWindow to window windowIndex
                    set activeTabIndex to active tab index of browserWindow
                    repeat with tabIndex from 1 to count of tabs of browserWindow
                        if playingResult is "" and tabIndex is not activeTabIndex then
                            set browserTab to tab tabIndex of browserWindow
                            set queryTabIndex to tabIndex
                            \(inspectTab)
                        end if
                    end repeat
                end repeat
            end if
            """
        }
    } else {
        backgroundTabTraversal = ""
    }

    let tabTraversal = activeTabTraversal + backgroundTabTraversal

    return """
    set playingResult to ""
    set activePausedResult to ""
    set pausedResult to ""
    set noMediaResult to ""
    set queryFailure to ""
    using terms from application "\(target.terminologyApplication)"
        try
            tell application \(target.applicationTarget)
                \(tabTraversal)
            end tell
        on error errorMessage number errorNumber
            if queryFailure is "" then set queryFailure to (errorNumber as text) & "|" & errorMessage
        end try
    end using terms from
    if playingResult is not "" then return playingResult
    if \(scanBackgroundTabs) and pausedResult is not "" then return pausedResult
    if activePausedResult is not "" then return activePausedResult
    if pausedResult is not "" then return pausedResult
    if noMediaResult is not "" then return noMediaResult
    if queryFailure is not "" then return "ERROR|" & queryFailure
    return ""
    """
}

private func browserCommandScript(
    for target: BrowserTarget,
    matchingURL url: String?,
    javascript: String,
    applyToAllMatches: Bool = false
) -> String {
    let matchCondition: String
    if let url {
        let targetURL = escapeAppleScriptString(url)
        if let components = URLComponents(string: url),
       let host = components.host?.lowercased(),
       (host == "youtube.com" || host.hasSuffix(".youtube.com")),
       components.path == "/watch",
       let videoID = components.queryItems?.first(where: { $0.name == "v" })?.value {
            matchCondition = "URL of browserTab contains \"v=\(escapeAppleScriptString(videoID))\""
        } else {
            matchCondition = "URL of browserTab is \"\(targetURL)\""
        }
    } else {
        matchCondition = target.isSafari
            ? "browserTab is current tab of browserWindow"
            : "tabIndex is active tab index of browserWindow"
    }
    let escapedJavaScript = escapeAppleScriptString(javascript)
    let commandScanCondition = applyToAllMatches ? "true" : "commandSent is false"
    let javascriptCommand = target.isSafari
        ? "do JavaScript (\"\(escapedJavaScript)\") in browserTab"
        : "execute tab tabIndex of window windowIndex javascript (\"\(escapedJavaScript)\")"

    return """
    set commandSent to false
    set matchingTabFound to false
    set commandResultText to ""
    set commandFailure to ""
    using terms from application "\(target.terminologyApplication)"
        try
            tell application \(target.applicationTarget)
                repeat with windowIndex from 1 to count of windows
                    if \(commandScanCondition) then
                        set browserWindow to window windowIndex
                        repeat with tabIndex from 1 to count of tabs of browserWindow
                            if \(commandScanCondition) then
                                set browserTab to tab tabIndex of browserWindow
                                try
                                    if \(matchCondition) then
                                        set matchingTabFound to true
                                        try
                                            set commandResult to \(javascriptCommand)
                                            set commandResultText to commandResult as text
                                            if commandResult is true then set commandSent to true
                                            if commandResultText begins with "paused:true" then set commandSent to true
                                            if commandResultText begins with "playing:true" then set commandSent to true
                                            if commandResultText begins with "pause-requested" then set commandSent to true
                                            if commandResultText begins with "play-requested" then set commandSent to true
                                        on error errorMessage number errorNumber
                                            set commandFailure to (errorNumber as text) & "|" & errorMessage
                                        end try
                                    end if
                                end try
                            end if
                        end repeat
                    end if
                end repeat
            end tell
        end try
    end using terms from
    if commandSent then return "sent|" & commandResultText
    if matchingTabFound then
        if commandFailure is not "" then return "javascript-error|" & commandFailure
        return "matched|" & commandResultText
    end if
    return "no-match"
    """
}

/// Selects the tab playing `url` and raises its window. Returns "visible" when the
/// tab is in an ordinary on-screen browser window, "hidden" when it is only in a
/// window the browser reports as not visible (a hidden browser, or the window of
/// a web app such as YouTube Music), and "" when no tab matches.
private func browserFocusScript(for target: BrowserTarget, matchingURL url: String) -> String {
    let targetURL = escapeAppleScriptString(url)
    let selectTabCommand = target.isSafari
        ? "set current tab of browserWindow to browserTab"
        : "set active tab index of browserWindow to tabIndex"

    return """
    set foundVisible to false
    set hiddenWindowIndex to 0
    set hiddenTabIndex to 0
    using terms from application "\(target.terminologyApplication)"
        try
            tell application \(target.applicationTarget)
                repeat with windowIndex from 1 to count of windows
                    if foundVisible is false then
                        set browserWindow to window windowIndex
                        set windowIsVisible to true
                        try
                            set windowIsVisible to visible of browserWindow
                        end try
                        repeat with tabIndex from 1 to count of tabs of browserWindow
                            if foundVisible is false then
                                set browserTab to tab tabIndex of browserWindow
                                set tabMatches to false
                                try
                                    set tabMatches to (URL of browserTab is "\(targetURL)")
                                end try
                                if tabMatches then
                                    if windowIsVisible then
                                        try
                                            \(selectTabCommand)
                                        end try
                                        try
                                            set index of browserWindow to 1
                                        end try
                                        try
                                            activate
                                        end try
                                        set foundVisible to true
                                    else if hiddenWindowIndex is 0 then
                                        set hiddenWindowIndex to windowIndex
                                        set hiddenTabIndex to tabIndex
                                    end if
                                end if
                            end if
                        end repeat
                    end if
                end repeat
                if foundVisible is false and hiddenWindowIndex is not 0 then
                    set browserWindow to window hiddenWindowIndex
                    set tabIndex to hiddenTabIndex
                    set browserTab to tab hiddenTabIndex of browserWindow
                    try
                        \(selectTabCommand)
                    end try
                end if
            end tell
        end try
    end using terms from
    if foundVisible then return "visible"
    if hiddenWindowIndex is not 0 then return "hidden"
    return ""
    """
}

/// Web-app shims (for example the YouTube Music Chrome app) that show `url`'s site.
private func runningWebAppBundleIdentifiers(for url: URL) -> [String] {
    let host = url.host?.lowercased() ?? ""
    if host == "music.youtube.com" || host.hasSuffix(".music.youtube.com") {
        return runningYouTubeMusicBundleIdentifiers()
    }
    return []
}

/// Brings an already-running app forward. Launch Services activation works from a
/// background accessory app, where `NSRunningApplication.activate` can be refused.
private func bringRunningAppForward(bundleIdentifier: String) -> Bool {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first,
          let bundleURL = app.bundleURL else { return false }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, _ in }
    return true
}

/// Runs `javascript` in one known tab: a single Apple Event instead of walking
/// every window and tab comparing URLs. Returns the result as text.
private func browserDirectScript(for target: BrowserTarget, location: String, javascript: String) -> String? {
    let parts = location.split(separator: ":")
    guard parts.count == 2, let windowID = Int(parts[0]), let tabReference = Int(parts[1]) else { return nil }
    let escaped = escapeAppleScriptString(javascript)
    let command = target.isSafari
        ? "set scriptResult to do JavaScript (\"\(escaped)\") in tab \(tabReference) of window id \(windowID)"
        : "set scriptResult to execute (tab id \(tabReference) of window id \(windowID)) javascript (\"\(escaped)\")"
    return """
    set scriptResult to ""
    using terms from application "\(target.terminologyApplication)"
        tell application \(target.applicationTarget)
            \(command)
        end tell
    end using terms from
    try
        return scriptResult as text
    on error
        return ""
    end try
    """
}

/// Lists every tab with media, as records separated by ASCII 30, each in the
/// same "STATE|json\n@location" form the polling script returns.
private func browserListScript(for target: BrowserTarget) -> String {
    let javascript = escapeAppleScriptString(browserMediaSnapshotJavaScript)
    let runInTab = target.isSafari
        ? "set mediaState to do JavaScript (\"\(javascript)\") in tab tabIndex of window windowIndex"
        : "set mediaState to execute tab tabIndex of window windowIndex javascript (\"\(javascript)\")"
    let locationExpression = target.isSafari
        ? "((id of window windowIndex) as text) & \":\" & (tabIndex as text)"
        : "((id of window windowIndex) as text) & \":\" & ((id of tab tabIndex of window windowIndex) as text)"
    return """
    set listing to ""
    set separator to character id 30
    using terms from application "\(target.terminologyApplication)"
        try
            tell application \(target.applicationTarget)
                repeat with windowIndex from 1 to count of windows
                    repeat with tabIndex from 1 to count of tabs of window windowIndex
                        try
                            \(runInTab)
                            if class of mediaState is text then
                                if mediaState starts with "PLAYING|" or mediaState starts with "PAUSED|" then
                                    set listing to listing & mediaState & linefeed & "@" & \(locationExpression) & separator
                                end if
                            end if
                        end try
                    end repeat
                end repeat
            end tell
        end try
    end using terms from
    return listing
    """
}

/// Every media source that is playing (plus paused ones), across Spotify and browsers.
private func queryAllMediaSources() -> [MediaSnapshot] {
    var sources: [MediaSnapshot] = []
    if let spotify = querySpotifyApp() { sources.append(spotify) }
    for target in browserTargets() where !target.bundleIdentifier.hasPrefix("com.google.Chrome.app.") {
        guard let listing = runAppleScript(browserListScript(for: target)) else { continue }
        for record in listing.components(separatedBy: "\u{1E}") where !record.isEmpty {
            guard var snapshot = mediaResult(from: record) else { continue }
            snapshot.browserBundleIdentifier = target.bundleIdentifier
            sources.append(snapshot)
        }
    }
    return sources
}

/// Re-reads one known tab (a pinned source).
private func queryBrowserSource(target: BrowserTarget, location: String) -> MediaSnapshot? {
    guard let script = browserDirectScript(for: target, location: location, javascript: browserMediaSnapshotJavaScript),
          let result = runAppleScript(script) else { return nil }
    guard var snapshot = mediaResult(from: result + "\n@" + location) else { return nil }
    snapshot.browserBundleIdentifier = target.bundleIdentifier
    return snapshot
}

private func browserTarget(bundleIdentifier: String?) -> BrowserTarget? {
    guard let bundleIdentifier, !bundleIdentifier.hasPrefix("com.google.Chrome.app.") else { return nil }
    return browserTargets().first { $0.bundleIdentifier == bundleIdentifier }
}

/// Small, self-contained volume script (no shared helper code), cheap to compile.
private func volumeJavaScript(_ level: Double) -> String {
    let value = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), min(max(level, 0), 1))
    return "(function(){var l=\(value);var p=document.querySelector('#movie_player');if(p&&typeof p.setVolume==='function'){p.setVolume(Math.round(l*100));if(l>0&&typeof p.unMute==='function')p.unMute();if(l===0&&typeof p.mute==='function')p.mute();return true;}var m=Array.from(document.querySelectorAll('audio,video')).filter(function(e){return !e.ended;});var a=m.find(function(e){return !e.paused;})||m.find(function(e){return e.currentTime>0;})||m[0];if(!a)return false;a.volume=l;a.muted=l===0;return true;})()"
}

private func browserCommandJavaScript(
    _ command: BrowserMediaCommand,
    position: TimeInterval? = nil
) -> String {
    let mediaSelection = """
    var queryDeep = function(selector, root){
        var matches = [];
        var visit = function(root){
            matches = matches.concat(Array.from(root.querySelectorAll(selector)));
            Array.from(root.querySelectorAll('*')).forEach(function(element){
                if(element.shadowRoot)visit(element.shadowRoot);
            });
        };
        visit(root || document);
        return matches;
    };
    var mediaElements = queryDeep('audio,video').filter(function(media){return !media.ended;});
    var media = mediaElements.find(function(item){return !item.paused;})
        || mediaElements.find(function(item){return item.currentTime > 0;})
        || mediaElements[0] || null;
    var youtubePlayerButton = document.querySelector('#movie_player .ytp-play-button');
    var findButton = function(pattern){
        if(youtubePlayerButton){
            var playerLabel = [youtubePlayerButton.getAttribute('aria-label'), youtubePlayerButton.getAttribute('title')]
                .filter(Boolean).join(' ').toLowerCase();
            if(pattern.test(playerLabel))return youtubePlayerButton;
        }
        return queryDeep('button,[role="button"],tp-yt-paper-icon-button').find(function(button){
            var label = [button.getAttribute('aria-label'), button.getAttribute('title'), button.innerText]
                .filter(Boolean).join(' ').toLowerCase();
            return pattern.test(label) && !button.disabled && button.getAttribute('aria-disabled') !== 'true';
        });
    };
    var activateButton = function(button){
        var innerButton = button && button.shadowRoot
            ? button.shadowRoot.querySelector('button,[role="button"]')
            : null;
        (innerButton || button).click();
        return true;
    };
    """

    let action: String
    switch command {
    case .play:
        action = "var player=document.querySelector('#movie_player');var playerButton=document.querySelector('#movie_player .ytp-play-button');var playerLabel=playerButton?[playerButton.getAttribute('aria-label'),playerButton.getAttribute('title')].filter(Boolean).join(' ').toLowerCase():'';var youtubeIsPaused=/\\bplay\\b/.test(playerLabel);if(player&&typeof player.playVideo==='function'){if(youtubeIsPaused){player.playVideo();return 'play-requested';}var state=player.getPlayerState();if(state!==1&&state!==3){player.playVideo();return 'play-requested';}return 'playing:true';}var youtubeVideo=document.querySelector('#movie_player video');if(youtubeVideo){if(!youtubeVideo.paused)return true;try{var playResult=youtubeVideo.play();if(playResult&&typeof playResult.catch==='function')playResult.catch(function(){});return !youtubeVideo.paused;}catch(_){return false;}}if(media){if(!media.paused)return true;try{var playResult=media.play();if(playResult&&typeof playResult.catch==='function')playResult.catch(function(){});return !media.paused;}catch(_){return false;}}var button=findButton(/^(play|resume)(\\b|$)/i);if(button){activateButton(button);return 'play-requested';}return false;"
    case .pause:
        action = "var player=document.querySelector('#movie_player');var playerButton=document.querySelector('#movie_player .ytp-play-button');var playerLabel=playerButton?[playerButton.getAttribute('aria-label'),playerButton.getAttribute('title')].filter(Boolean).join(' ').toLowerCase():'';var youtubeIsPlaying=/\\bpause\\b/.test(playerLabel);if(player&&typeof player.pauseVideo==='function'){if(youtubeIsPlaying){player.pauseVideo();return 'pause-requested';}var state=player.getPlayerState();if(state===1||state===3){player.pauseVideo();return 'pause-requested';}return 'paused:true';}var youtubeVideo=document.querySelector('#movie_player video');if(youtubeVideo){if(!youtubeVideo.paused)youtubeVideo.pause();return 'paused:'+youtubeVideo.paused;}if(media){if(!media.paused)media.pause();return 'paused:'+media.paused;}return 'paused:false';"
    case .toggle:
        action = "var player=document.querySelector('#movie_player');var playerButton=document.querySelector('#movie_player .ytp-play-button');var playerLabel=playerButton?[playerButton.getAttribute('aria-label'),playerButton.getAttribute('title')].filter(Boolean).join(' ').toLowerCase():'';if(player&&typeof player.playVideo==='function'&&playerButton){if(/\\bpause\\b/.test(playerLabel)){player.pauseVideo();return 'pause-requested';}if(/\\bplay\\b/.test(playerLabel)){player.playVideo();return 'play-requested';}}if(player&&typeof player.getPlayerState==='function'){var state=player.getPlayerState();if(state===1||state===3){player.pauseVideo();return 'pause-requested';}player.playVideo();return 'play-requested';}var youtubeVideo=document.querySelector('#movie_player video');if(youtubeVideo){if(!youtubeVideo.paused){youtubeVideo.pause();return 'pause-requested';}try{var playResult=youtubeVideo.play();if(playResult&&typeof playResult.catch==='function')playResult.catch(function(){});return 'play-requested';}catch(_){return false;}}if(media){if(!media.paused){media.pause();return 'pause-requested';}try{var playResult=media.play();if(playResult&&typeof playResult.catch==='function')playResult.catch(function(){});return 'play-requested';}catch(_){return false;}}return false;"
    case .next:
        action = "var host=location.hostname.toLowerCase().replace(/^www\\./,'');var isEnabled=function(item){return !item.disabled&&item.getAttribute('aria-disabled')!=='true';};var clickTrackButton=function(item){if(!item)return false;item.click();return true;};var playerBar=host==='music.youtube.com'?queryDeep('ytmusic-player-bar')[0]:null;var button=playerBar?queryDeep('#next-button,[data-testid*=skip-forward],[data-testid*=next-track],[data-testid*=next-button]',playerBar).find(isEnabled):null;if(!button&&host==='youtube.com')button=queryDeep('.ytp-next-button').find(isEnabled);if(!button)button=queryDeep('[data-testid*=skip-forward],[data-testid*=next-track],[data-testid*=next-button],#next-button,.ytp-next-button').find(isEnabled);if(!button)button=findButton(/\\b(next|skip forward|next song|next track|go to next)\\b/i);if(button)return clickTrackButton(button);return false;"
    case .previous:
        action = "var host=location.hostname.toLowerCase().replace(/^www\\./,'');var isEnabled=function(item){return !item.disabled&&item.getAttribute('aria-disabled')!=='true';};var clickTrackButton=function(item){if(!item)return false;item.click();return true;};var playerBar=host==='music.youtube.com'?queryDeep('ytmusic-player-bar')[0]:null;var button=playerBar?queryDeep('#previous-button,[data-testid*=skip-back],[data-testid*=previous-track],[data-testid*=previous-button]',playerBar).find(isEnabled):null;if(!button&&host==='youtube.com')button=queryDeep('.ytp-prev-button').find(isEnabled);if(!button)button=queryDeep('[data-testid*=skip-back],[data-testid*=previous-track],[data-testid*=previous-button],#previous-button,.ytp-prev-button').find(isEnabled);if(!button)button=findButton(/\\b(previous|skip back|previous song|previous track|go to previous)\\b/i);if(button)return clickTrackButton(button);return false;"
    case .seek:
        let targetPosition = max(0, position ?? 0)
        action = "if(!media || !Number.isFinite(media.duration))return false;media.currentTime=Math.min(\(targetPosition),media.duration);return true;"
    case .volume:
        // `position` carries the level (0...1) for this command.
        let level = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), min(max(position ?? 1, 0), 1))
        action = "var level=\(level);var player=document.querySelector('#movie_player');if(player&&typeof player.setVolume==='function'){player.setVolume(Math.round(level*100));if(typeof player.unMute==='function'&&level>0)player.unMute();if(typeof player.mute==='function'&&level===0)player.mute();return true;}if(media){media.volume=level;media.muted=level===0;return true;}return false;"
    }

    return """
    (function(){
        \(mediaSelection)
        \(action)
    })()
    """
}

private func queryBrowserMedia(scanBackgroundTabs: Bool) -> MediaQueryOutcome {
    var pausedCandidate: MediaSnapshot?
    var lastError: String?
    var lastErrorPriority = 0
    var chromeReturnedNoMedia = false
    let youtubeMusicIsRunning = !runningYouTubeMusicBundleIdentifiers().isEmpty

    func recordError(_ error: String, for target: BrowserTarget) {
        let normalized = error.lowercased()
        var priority: Int
        if normalized.contains("-1743") || normalized.contains("not authorized to send apple events") {
            priority = 3
        } else if normalized.contains("javascript") &&
                    (normalized.contains("turned off") || normalized.contains("disabled") || normalized.contains("not allowed")) {
            priority = 2
        } else {
            priority = 1
        }
        if target.bundleIdentifier == "com.google.Chrome" { priority += 2 }
        if priority > lastErrorPriority {
            lastError = error
            lastErrorPriority = priority
        }
    }

    let targets = browserTargets()
    for target in targets {
        let script = browserQueryScript(for: target, scanBackgroundTabs: scanBackgroundTabs)
        let rawResult = runAppleScript(script, includeErrorDetails: true)
        if let rawResult, rawResult.hasPrefix("ERROR|") {
            let appName: String
            if target.bundleIdentifier.hasPrefix("com.google.Chrome.app.") {
                appName = "YouTube Music"
            } else if youtubeMusicIsRunning && target.bundleIdentifier == "com.google.Chrome" {
                appName = "YouTube Music via Google Chrome"
            } else {
                appName = target.terminologyApplication
            }
            recordError("\(appName): \(rawResult.dropFirst("ERROR|".count))", for: target)
            continue
        }
        guard var snapshot = mediaResult(from: rawResult) else {
            if target.bundleIdentifier == "com.google.Chrome",
               rawResult == "" || rawResult?.hasPrefix("NO_MEDIA") == true {
                chromeReturnedNoMedia = true
            }
            continue
        }
        snapshot.browserBundleIdentifier = target.bundleIdentifier
        if snapshot.isPlaying { return MediaQueryOutcome(snapshot: snapshot, browserError: nil) }
        if pausedCandidate == nil { pausedCandidate = snapshot }
    }
    if lastError == nil, youtubeMusicIsRunning {
        lastError = "YouTube Music is open but did not report a track. Check MacNotch’s Chrome automation access and Chrome’s JavaScript from Apple Events setting."
    }
    if lastError == nil, chromeReturnedNoMedia && !scanBackgroundTabs {
        lastError = "Google Chrome did not report media from the active tab."
    }
    return MediaQueryOutcome(snapshot: pausedCandidate, browserError: lastError)
}

private func querySpotifyApp() -> MediaSnapshot? {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: spotifyBundleIdentifier).isEmpty else {
        return nil
    }
    let script = #"""
    set trackData to {}
    try
        tell application "Spotify"
            if player state is playing or player state is paused then
                set currentTrack to current track
                set end of trackData to (name of currentTrack) as text
                set end of trackData to (artist of currentTrack) as text
                set end of trackData to (album of currentTrack) as text
                set artworkURL to ""
                try
                    set artworkURL to (artwork url of currentTrack) as text
                end try
                set end of trackData to artworkURL
                set end of trackData to (player position) as text
                set end of trackData to (duration of currentTrack) as text
                set end of trackData to (player state) as text
                set end of trackData to (sound volume) as text
            end if
        end tell
    end try
    return trackData
    """#

    guard let descriptor = runAppleScriptDescriptor(script), descriptor.numberOfItems >= 7 else {
        return nil
    }
    let values = (1...max(7, min(descriptor.numberOfItems, 8))).map { descriptor.atIndex($0)?.stringValue ?? "" }
    guard !values[0].isEmpty else { return nil }
    return MediaSnapshot(
        url: nil,
        site: "Spotify",
        title: values[0],
        artist: values[1].isEmpty ? nil : values[1],
        album: values[2].isEmpty ? nil : values[2],
        artwork: values[3].isEmpty ? nil : values[3],
        isPlaying: values[6].lowercased() == "playing",
        position: sanitizedTime(Double(values[4])),
        duration: sanitizedTime(Double(values[5]).map { $0 / 1_000 }, allowZero: false),
        volume: values.count > 7 ? Double(values[7]).map { min(max($0 / 100, 0), 1) } : nil
    )
}

private func queryCurrentMedia(scanBackgroundTabs: Bool = false) -> MediaQueryOutcome {
    let spotify = querySpotifyApp()
    if spotify?.isPlaying == true {
        return MediaQueryOutcome(snapshot: spotify, browserError: nil)
    }
    let browser = queryBrowserMedia(scanBackgroundTabs: scanBackgroundTabs)
    if browser.snapshot?.isPlaying == true { return browser }
    return MediaQueryOutcome(snapshot: spotify ?? browser.snapshot, browserError: browser.browserError)
}

@MainActor
final class MediaRemoteService: ObservableObject {
    static let shared = MediaRemoteService()

    @Published var trackTitle: String?
    @Published var artistName: String?
    @Published var albumTitle: String?
    @Published var artwork: NSImage?
    @Published var isPlaying: Bool = false
    @Published var playbackPosition: TimeInterval = 0
    @Published var trackDuration: TimeInterval = 0
    @Published var trackGeneration = 0
    @Published var appName: String?
    @Published var artworkPalette = MediaArtworkPalette.fallback
    @Published var detectionHint: String?
    /// Volume of the player that is playing (0...1), or nil when it can't be set.
    @Published private(set) var sourceVolume: Double?
    /// Players that have media right now, for choosing which one to control.
    @Published private(set) var mediaSources: [MediaSourceOption] = []
    /// The source being controlled, and whether the user pinned it.
    @Published private(set) var currentSourceID: String?
    @Published private(set) var pinnedSourceID: String?
    @Published var mediaCommandStatus: String?

    private var cancellables = Set<AnyCancellable>()
    private var positionTimer: AnyCancellable?
    private var positionStart: Date?
    private var positionAtStart: TimeInterval = 0
    private var requestedArtworkURL: String?
    private var consecutiveBrowserMisses = 0
    private var browserQueryInFlight = false
    private var backgroundBrowserQueryInFlight = false
    private var lastBackgroundBrowserQueryAt = Date.distantPast
    /// Background-tab scans run JavaScript in every open tab of every browser,
    /// so keep them rare unless the Now Playing panel is on screen.
    private var backgroundBrowserQueryInterval: TimeInterval { isInteractive ? 6 : 20 }
    private var pollWorkItem: DispatchWorkItem?
    /// True while the Now Playing panel is visible; enables faster polling.
    private var isInteractive = false
    /// True while the displays or the system sleep, or the user session is inactive.
    private var isSuspended = false
    private var mediaCommandGeneration = 0
    private var mediaSnapshotGeneration = 0
    private var currentBrowserURL: String?
    private var currentBrowserBundleIdentifier: String?
    private var currentTrackIdentity: String?
    private var pendingTrackProgress: PendingTrackProgress?
    private var hasStartedObserving = false
    private var startupRefreshWorkItems: [DispatchWorkItem] = []
    private var refreshPendingAfterCurrentQuery = false
    private var volumeCommandInFlight = false
    private var pendingVolume: Double?
    private var lastVolumeChangeAt = Date.distantPast
    /// Window/tab of the current browser source, for one-step commands.
    private var currentSourceLocation: String?
    /// Every source seen in the last listing, keyed by `MediaSourceOption.id`.
    private var listedSnapshots: [String: MediaSnapshot] = [:]
    private var sourceListingInFlight = false
    private var lastSourceListingAt = Date.distantPast
    /// Source the user chose to control; nil follows whatever is playing.
    private var pinnedSnapshot: MediaSnapshot?

    private init() {
        // Don't start Apple Events or publish observable state while Swift's static
        // singleton initializer is holding its once lock. SwiftUI can re-enter this
        // accessor during view construction, which otherwise aborts with a recursive lock.
        DispatchQueue.main.async { [weak self] in
            self?.startMonitoring()
        }
    }

    // MARK: - Observe Now Playing
    func startMonitoring() {
        guard !hasStartedObserving else {
            refresh()
            return
        }
        hasStartedObserving = true

        // Keep the system now-playing notification as a low-priority fallback.
        NotificationCenter.default.publisher(
            for: NSNotification.Name("MPNowPlayingInfoCenterNowPlayingInfoDidChangeNotification")
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self,
                      let terminatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleIdentifier = terminatedApp.bundleIdentifier else { return }
                let endedCurrentBrowser = bundleIdentifier == self.currentBrowserBundleIdentifier
                    || (bundleIdentifier == youtubeMusicAppBundleIdentifier
                        && self.currentBrowserURL?.localizedCaseInsensitiveContains("music.youtube.com") == true)
                let endedSpotify = self.currentBrowserURL == nil && self.appName == "Spotify"
                    && bundleIdentifier == spotifyBundleIdentifier
                if endedCurrentBrowser || endedSpotify {
                    self.clearCurrentMedia()
                }
            }
            .store(in: &cancellables)

        // Stop all polling while nobody can see the notch.
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspaceCenter.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.setSuspended(true) }
                .store(in: &cancellables)
        }
        for name in [NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceCenter.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.setSuspended(false) }
                .store(in: &cancellables)
        }

        refresh()
        schedulePoll()

        // Browser media sessions can become readable a little after app launch
        // (especially when a browser/PWA is restoring an already-playing tab).
        // Retry discovery during startup instead of requiring the user to relaunch.
        for delay in [0.6, 1.8, 4.0] {
            let workItem = DispatchWorkItem { [weak self] in
                self?.refresh()
            }
            startupRefreshWorkItems.append(workItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    func refresh() {
        refreshNowPlaying(queueIfBusy: true)
    }

    /// Call when the Now Playing panel appears or disappears. Polling is fast
    /// only while it is visible; otherwise it backs off to save battery.
    func setInteractive(_ interactive: Bool) {
        guard isInteractive != interactive else { return }
        isInteractive = interactive
        if interactive {
            refresh()
            refreshSourceList(force: true)
        }
        schedulePoll()
    }

    private var pollInterval: TimeInterval {
        if isInteractive { return 1 }
        if isPlaying { return 2 }
        return 4
    }

    /// Adaptive polling loop. Apple Events into browsers are expensive, so the
    /// interval depends on whether anything is playing and whether the panel is open.
    private func schedulePoll() {
        pollWorkItem?.cancel()
        pollWorkItem = nil
        guard hasStartedObserving, !isSuspended else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pollWorkItem = nil
            self.refreshNowPlaying()
            if self.isInteractive { self.refreshSourceList() }
            self.schedulePoll()
        }
        pollWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + pollInterval, execute: workItem)
    }

    private func setSuspended(_ suspended: Bool) {
        guard isSuspended != suspended else { return }
        isSuspended = suspended
        if suspended {
            pollWorkItem?.cancel()
            pollWorkItem = nil
            startupRefreshWorkItems.forEach { $0.cancel() }
            startupRefreshWorkItems.removeAll()
            positionTimer?.cancel()
            positionTimer = nil
        } else {
            refresh()
            schedulePoll()
        }
    }

    private func refreshNowPlaying(queueIfBusy: Bool = false) {
        // Apple Events can stall for seconds when a browser is busy. Keep that work off
        // the main thread so polling never freezes the notch UI.
        guard !browserQueryInFlight else {
            if queueIfBusy { refreshPendingAfterCurrentQuery = true }
            return
        }
        browserQueryInFlight = true
        let queryGeneration = mediaCommandGeneration
        if let pinned = pinnedSnapshot {
            refreshPinnedSource(pinned, queryGeneration: queryGeneration, queueIfBusy: queueIfBusy)
            return
        }
        // Also read the tab currently shown, directly. Otherwise, once it pauses,
        // the scan can keep returning some other paused tab and the shown one
        // looks like it is still playing (its clock keeps running).
        let currentTarget = currentBrowserURL == nil ? nil : browserTarget(bundleIdentifier: currentBrowserBundleIdentifier)
        let currentLocation = currentSourceLocation
        browserAutomationQueue.async { [weak self] in
            let scanned = queryCurrentMedia()
            var result = scanned
            if scanned.snapshot?.isPlaying != true,
               let currentTarget, let currentLocation,
               let current = queryBrowserSource(target: currentTarget, location: currentLocation) {
                result = MediaQueryOutcome(snapshot: current, browserError: nil)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.browserQueryInFlight = false
                let refreshPending = self.refreshPendingAfterCurrentQuery
                self.refreshPendingAfterCurrentQuery = false
                guard self.mediaCommandGeneration == queryGeneration else {
                    self.refreshNowPlaying()
                    return
                }
                if let snapshot = result.snapshot {
                    let unrelatedPausedTab = !snapshot.isPlaying
                        && self.currentBrowserURL != nil
                        && snapshot.url != self.currentBrowserURL
                    if unrelatedPausedTab {
                        // Keep the known media tab visible while the full scan
                        // checks whether another tab is actively playing.
                        self.scheduleBackgroundBrowserQueryIfNeeded()
                    } else {
                        self.applyMediaSnapshot(snapshot)
                        self.detectionHint = nil
                        self.consecutiveBrowserMisses = 0
                    }
                    if !snapshot.isPlaying,
                       snapshot.url != nil || self.currentBrowserURL != nil || !browserTargets().isEmpty {
                        self.scheduleBackgroundBrowserQueryIfNeeded()
                    }
                    if refreshPending { self.refreshNowPlaying() }
                    return
                }
                self.detectionHint = self.mediaDetectionHint(for: result.browserError)
                self.handleBrowserQueryMiss()
                self.scheduleBackgroundBrowserQueryIfNeeded()
                if refreshPending { self.refreshNowPlaying() }
            }
        }
    }

    /// While the user has chosen a source, re-read only that one (one Apple Event).
    /// If it has gone away, return to following whatever is playing.
    private func refreshPinnedSource(_ pinned: MediaSnapshot, queryGeneration: Int, queueIfBusy: Bool) {
        let target = browserTarget(bundleIdentifier: pinned.browserBundleIdentifier)
        let location = pinned.location
        let isSpotify = pinned.url == nil
        browserAutomationQueue.async { [weak self] in
            let snapshot: MediaSnapshot?
            if isSpotify {
                snapshot = querySpotifyApp()
            } else if let target, let location {
                snapshot = queryBrowserSource(target: target, location: location)
            } else {
                snapshot = nil
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.browserQueryInFlight = false
                let refreshPending = self.refreshPendingAfterCurrentQuery
                self.refreshPendingAfterCurrentQuery = false
                guard self.pinnedSnapshot.map(sourceID(for:)) == sourceID(for: pinned) else {
                    self.refreshNowPlaying()
                    return
                }
                guard self.mediaCommandGeneration == queryGeneration else {
                    self.refreshNowPlaying()
                    return
                }
                if let snapshot {
                    self.pinnedSnapshot = snapshot
                    self.applyMediaSnapshot(snapshot)
                    self.detectionHint = nil
                } else {
                    self.selectSource(nil)
                }
                if refreshPending { self.refreshNowPlaying() }
            }
        }
    }

    // MARK: - Choosing the source

    /// Pins the given source (from `mediaSources`), or follows whatever is playing when nil.
    func selectSource(_ id: String?) {
        mediaCommandGeneration += 1
        if let id, let snapshot = listedSnapshots[id] {
            pinnedSnapshot = snapshot
            pinnedSourceID = id
            applyMediaSnapshot(snapshot)
        } else {
            pinnedSnapshot = nil
            pinnedSourceID = nil
        }
        refreshNowPlaying(queueIfBusy: true)
    }

    /// Lists every player with media. Runs while the Now Playing panel is open,
    /// since it executes the detection script in every tab.
    func refreshSourceList(force: Bool = false) {
        guard !sourceListingInFlight,
              force || Date().timeIntervalSince(lastSourceListingAt) >= 8 else { return }
        // A listing runs the detection script in every tab; don't make volume
        // changes queue behind it while the slider is being dragged.
        guard force || (Date().timeIntervalSince(lastVolumeChangeAt) > 3 && !volumeCommandInFlight) else { return }
        sourceListingInFlight = true
        lastSourceListingAt = Date()
        browserAutomationQueue.async { [weak self] in
            let snapshots = queryAllMediaSources()
            DispatchQueue.main.async {
                guard let self else { return }
                self.sourceListingInFlight = false
                var byID: [String: MediaSnapshot] = [:]
                for snapshot in snapshots where byID[sourceID(for: snapshot)] == nil {
                    byID[sourceID(for: snapshot)] = snapshot
                }
                self.listedSnapshots = byID
                // Playing sources first, then paused ones (so they can be resumed).
                let options = byID.map { id, snapshot in
                    MediaSourceOption(
                        id: id,
                        site: snapshot.site,
                        title: snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines),
                        isPlaying: snapshot.isPlaying
                    )
                }
                .sorted { lhs, rhs in
                    if (lhs.id == self.currentSourceID) != (rhs.id == self.currentSourceID) {
                        return lhs.id == self.currentSourceID
                    }
                    if lhs.isPlaying != rhs.isPlaying { return lhs.isPlaying }
                    return lhs.site.localizedCaseInsensitiveCompare(rhs.site) == .orderedAscending
                }
                .prefix(6)
                .map { $0 }
                if options != self.mediaSources { self.mediaSources = options }
            }
        }
    }

    private func scheduleBackgroundBrowserQueryIfNeeded() {
        guard pinnedSnapshot == nil,
              !backgroundBrowserQueryInFlight,
              Date().timeIntervalSince(lastBackgroundBrowserQueryAt) >= backgroundBrowserQueryInterval else { return }
        backgroundBrowserQueryInFlight = true
        lastBackgroundBrowserQueryAt = Date()
        let commandGeneration = mediaCommandGeneration
        let observedTrackGeneration = trackGeneration
        let observedTrackIdentity = currentTrackIdentity
        let observedBrowserURL = currentBrowserURL
        let observedPlayingState = isPlaying
        backgroundBrowserAutomationQueue.async { [weak self] in
            let result = queryBrowserMedia(scanBackgroundTabs: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.backgroundBrowserQueryInFlight = false
                guard self.pinnedSnapshot == nil,
                      self.mediaCommandGeneration == commandGeneration,
                      self.trackGeneration == observedTrackGeneration,
                      self.currentTrackIdentity == observedTrackIdentity,
                      self.currentBrowserURL == observedBrowserURL,
                      self.isPlaying == observedPlayingState else { return }
                if let snapshot = result.snapshot {
                    let unrelatedPausedTab = !snapshot.isPlaying
                        && self.currentBrowserURL != nil
                        && snapshot.url != self.currentBrowserURL
                    if unrelatedPausedTab {
                        self.recordBackgroundBrowserMiss()
                    } else {
                        self.applyMediaSnapshot(snapshot)
                        self.detectionHint = nil
                        self.consecutiveBrowserMisses = 0
                    }
                } else if let error = result.browserError {
                    self.detectionHint = self.mediaDetectionHint(for: error)
                } else {
                    self.recordBackgroundBrowserMiss()
                }
            }
        }
    }

    private func recordBackgroundBrowserMiss() {
        guard currentBrowserURL != nil else { return }
        consecutiveBrowserMisses += 1
        if consecutiveBrowserMisses >= 3 { clearCurrentMedia() }
    }

    private func mediaDetectionHint(for error: String?) -> String? {
        guard let error else { return nil }
        let normalized = error.lowercased()
        let browserName = error.components(separatedBy: ":").first ?? "your browser"
        if normalized.contains("no media snapshot returned") {
            return "\(browserName) did not report a media session. Keep the playing tab active and refresh the page once."
        }
        let settingBrowserName = browserName.localizedCaseInsensitiveContains("youtube music")
            ? "Chrome"
            : browserName
        if normalized.contains("-1743") || normalized.contains("not authorized to send apple events") {
            return "Allow MacNotch to control \(browserName) in System Settings → Privacy & Security → Automation."
        }
        if normalized.contains("javascript") &&
            (normalized.contains("turned off") || normalized.contains("disabled") || normalized.contains("not allowed")) {
            if settingBrowserName.localizedCaseInsensitiveContains("safari") {
                return "In Safari, enable Develop → Allow JavaScript from Apple Events."
            }
            return "In \(settingBrowserName), enable View → Developer → Allow JavaScript from Apple Events."
        }
        let detail = String(error.prefix(160)).replacingOccurrences(of: "\n", with: " ")
        return "Browser media access failed: \(detail)"
    }

    private func handleBrowserQueryMiss() {
        if let sourceBundleIdentifier = currentBrowserBundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: sourceBundleIdentifier).isEmpty {
            clearCurrentMedia()
            return
        }
        if currentBrowserURL == nil, appName == "Spotify",
           NSRunningApplication.runningApplications(withBundleIdentifier: spotifyBundleIdentifier).isEmpty {
            clearCurrentMedia()
            return
        }
        // Once a browser tab owns the current snapshot, the system now-playing
        // center can keep reporting its last playing rate after the tab pauses.
        // Trust fresh browser snapshots and allow repeated misses to clear stale
        // browser state instead of reviving it from that cached system value.
        if currentBrowserURL == nil, fetchSystemNowPlaying() {
            consecutiveBrowserMisses = 0
            return
        }
        if appName != nil {
            consecutiveBrowserMisses += 1
            // Browser Apple Events can briefly fail during navigation or media
            // transitions. Keep the current song visible until repeated misses.
            if consecutiveBrowserMisses >= 5, !backgroundBrowserQueryInFlight {
                clearCurrentMedia()
            }
        }
    }

    private func clearCurrentMedia() {
        mediaCommandGeneration += 1
        mediaSnapshotGeneration += 1
        trackTitle = nil
        artistName = nil
        albumTitle = nil
        artwork = nil
        artworkPalette = .fallback
        isPlaying = false
        playbackPosition = 0
        trackDuration = 0
        appName = nil
        detectionHint = nil
        requestedArtworkURL = nil
        currentBrowserURL = nil
        currentBrowserBundleIdentifier = nil
        currentTrackIdentity = nil
        trackGeneration += 1
        pendingTrackProgress = nil
        consecutiveBrowserMisses = 0
        sourceVolume = nil
        currentSourceLocation = nil
        currentSourceID = nil
        pinnedSnapshot = nil
        pinnedSourceID = nil
        stopPositionTimer()
    }

    /// Browser tabs use the standard Media Session API when the site provides it,
    /// with HTML audio/video elements as a fallback. Spotify's desktop app is read
    /// through its AppleScript dictionary.
    private func applyMediaSnapshot(_ rawSnapshot: MediaSnapshot) {
        let snapshot = MediaSnapshot(
            url: rawSnapshot.url,
            site: rawSnapshot.site,
            title: rawSnapshot.title,
            artist: rawSnapshot.artist,
            album: rawSnapshot.album,
            artwork: rawSnapshot.artwork,
            isPlaying: rawSnapshot.isPlaying,
            position: sanitizedTime(rawSnapshot.position),
            duration: sanitizedTime(rawSnapshot.duration, allowZero: false),
            volume: rawSnapshot.volume.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil },
            browserBundleIdentifier: rawSnapshot.browserBundleIdentifier,
            location: rawSnapshot.location
        )
        let resolvedTitle = snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedTitle.isEmpty else { return }
        mediaSnapshotGeneration += 1
        let resolvedArtist = snapshot.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = mediaTrackIdentity(
            title: resolvedTitle,
            artist: resolvedArtist,
            album: snapshot.album,
            url: snapshot.url
        )
        let trackChanged = currentTrackIdentity != identity
        let titleChanged = trackTitle != resolvedTitle
        let previousPosition = playbackPosition
        let previousDuration = trackDuration
        let snapshotRepeatsPreviousProgress = trackChanged && previousDuration > 0 &&
            snapshot.position.map { $0 > 15 && abs($0 - previousPosition) <= 12 } == true &&
            snapshot.duration.map { abs($0 - previousDuration) <= 1.5 } == true

        if trackChanged {
            currentTrackIdentity = identity
            trackGeneration += 1
            playbackPosition = 0
            trackDuration = snapshot.duration ?? 0
            pendingTrackProgress = snapshotRepeatsPreviousProgress
                ? PendingTrackProgress(title: resolvedTitle, previousDuration: previousDuration)
                : nil
            artwork = nil
            artworkPalette = .fallback
            requestedArtworkURL = nil
        }
        if titleChanged {
            trackTitle = resolvedTitle
        }
        if currentBrowserURL != snapshot.url {
            currentBrowserURL = snapshot.url
        }
        currentBrowserBundleIdentifier = snapshot.url == nil ? nil : snapshot.browserBundleIdentifier
        let artist = (resolvedArtist?.isEmpty == false ? resolvedArtist : nil) ?? snapshot.site
        if artistName != artist { artistName = artist }
        if albumTitle != snapshot.album { albumTitle = snapshot.album }

        var holdProgressForTrackTransition = false
        if let pendingTrackProgress, pendingTrackProgress.title == resolvedTitle {
            let positionLooksFresh = snapshot.position.map { $0 <= 15 } == true
            let durationChanged = snapshot.duration.map {
                abs($0 - pendingTrackProgress.previousDuration) > 1.5
            } == true
            if positionLooksFresh || durationChanged {
                self.pendingTrackProgress = nil
            } else {
                holdProgressForTrackTransition = true
            }
        }

        if holdProgressForTrackTransition {
            // The browser can briefly report the previous song's timestamp
            // after its metadata has changed. Keep the new song at zero while
            // its duration and playback timer continue updating.
        } else {
            if let newPosition = snapshot.position,
               abs(playbackPosition - newPosition) > 0.2 { playbackPosition = newPosition }
        }
        if let newDuration = snapshot.duration,
           abs(trackDuration - newDuration) > 0.2 { trackDuration = newDuration }
        if let artworkURL = snapshot.artwork {
            loadArtwork(from: artworkURL, for: resolvedTitle, source: snapshot.site)
        } else if requestedArtworkURL != nil || artwork != nil {
            requestedArtworkURL = nil
            artwork = nil
            artworkPalette = .fallback
        }
        if isPlaying != snapshot.isPlaying { isPlaying = snapshot.isPlaying }
        if appName != snapshot.site { appName = snapshot.site }
        currentSourceLocation = snapshot.url == nil ? nil : snapshot.location
        let newSourceID = sourceID(for: snapshot)
        if currentSourceID != newSourceID { currentSourceID = newSourceID }
        // Don't let a poll taken mid-drag pull the slider back.
        if Date().timeIntervalSince(lastVolumeChangeAt) > 2.5, pendingVolume == nil, !volumeCommandInFlight {
            let reported = snapshot.volume
            if reported == nil || sourceVolume == nil || abs((reported ?? 0) - (sourceVolume ?? 0)) > 0.01 {
                sourceVolume = reported
            }
        }
        if isPlaying {
            positionAtStart = playbackPosition
            positionStart = Date()
            if positionTimer == nil { startPositionTimer() }
        } else {
            stopPositionTimer()
        }
    }

    private func loadArtwork(from value: String, for title: String, source: String) {
        guard let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              url.host != nil,
              requestedArtworkURL != value else { return }
        requestedArtworkURL = value
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data, let image = NSImage(data: data) else {
                DispatchQueue.main.async {
                    if self.requestedArtworkURL == value { self.requestedArtworkURL = nil }
                }
                return
            }
            let palette = extractArtworkPalette(from: data) ?? .fallback
            DispatchQueue.main.async {
                guard self.appName == source, self.trackTitle == title else { return }
                self.artwork = image
                self.artworkPalette = palette
            }
        }.resume()
    }

    private func fetchSystemNowPlaying() -> Bool {
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        guard let title = info?[MPMediaItemPropertyTitle] as? String, !title.isEmpty else { return false }
        mediaSnapshotGeneration += 1
        let artist = info?[MPMediaItemPropertyArtist] as? String
        let album = info?[MPMediaItemPropertyAlbumTitle] as? String
        let identity = mediaTrackIdentity(title: title, artist: artist, album: album, url: nil)
        let trackChanged = currentTrackIdentity != identity
        if trackChanged {
            currentTrackIdentity = identity
            trackGeneration += 1
            trackTitle = title
            playbackPosition = 0
            trackDuration = 0
            artwork = nil
            artworkPalette = .fallback
            pendingTrackProgress = nil
        }
        let titleChanged = trackTitle != title
        if titleChanged {
            trackTitle = title
            artworkPalette = .fallback
            pendingTrackProgress = nil
        }
        if artistName != artist { artistName = artist }
        if albumTitle != album { albumTitle = album }
        if let duration = sanitizedTime(info?[MPMediaItemPropertyPlaybackDuration] as? TimeInterval, allowZero: false),
           abs(trackDuration - duration) > 0.2 { trackDuration = duration }
        if let position = sanitizedTime(info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval),
           abs(playbackPosition - position) > 0.2 { playbackPosition = position }
        let rate = info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double ?? 0
        if isPlaying != (rate > 0) { isPlaying = rate > 0 }

        // Artwork
        if let artworkItem = info?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork {
            // Each call returns a new NSImage instance, so only replace the artwork
            // (and redo the palette extraction) when the track actually changed.
            if artwork != nil && !titleChanged && !trackChanged {
                // Keep the current artwork and palette.
            } else if let newArtwork = artworkItem.image(at: CGSize(width: 80, height: 80)) {
                artwork = newArtwork
                artworkPalette = newArtwork.tiffRepresentation.flatMap(extractArtworkPalette(from:)) ?? .fallback
            } else {
                artwork = nil
                if artworkPalette != .fallback { artworkPalette = .fallback }
            }
        } else {
            if artwork != nil { artwork = nil }
            if artworkPalette != .fallback { artworkPalette = .fallback }
        }
        currentBrowserURL = nil
        currentBrowserBundleIdentifier = nil
        if sourceVolume != nil { sourceVolume = nil }
        if appName != nil { requestedArtworkURL = nil }
        if appName != nil { appName = nil }

        // Start position timer for smooth scrubber
        if isPlaying {
            positionAtStart = playbackPosition
            positionStart = Date()
            startPositionTimer()
        } else {
            stopPositionTimer()
        }
        return true
    }

    // MARK: - Smooth Position
    private func startPositionTimer() {
        let start = positionStart
        stopPositionTimer()
        positionStart = start
        guard !isSuspended else { return }
        // The UI only shows whole seconds; a 1s tick with tolerance lets macOS
        // coalesce wakeups instead of re-rendering every observer twice a second.
        positionTimer = Timer.publish(every: 1, tolerance: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, let start = self.positionStart else { return }
                let elapsed = self.positionAtStart + Date().timeIntervalSince(start)
                self.playbackPosition = self.trackDuration > 0
                    ? min(elapsed, self.trackDuration)
                    : elapsed
            }
    }

    private func mediaTrackIdentity(
        title: String,
        artist: String?,
        album: String?,
        url: String?
    ) -> String {
        let normalized: (String?) -> String = { value in
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        var stableURL = ""
        if let url, let components = URLComponents(string: url) {
            let host = components.host?.lowercased() ?? ""
            let path = components.path.lowercased()
            let trackParameter = components.queryItems?.first(where: {
                ["v", "i", "track", "video_id"].contains($0.name.lowercased())
            })?.value?.lowercased() ?? ""
            stableURL = [host, path, trackParameter].joined(separator: ":")
        }
        return [stableURL, normalized(title), normalized(artist), normalized(album)]
            .joined(separator: "|")
    }

    private func stopPositionTimer() {
        positionTimer?.cancel()
        positionTimer = nil
        positionStart = nil
    }

    // MARK: - Playback Controls (via system remote command centre)
    func play() {
        issue(.play, fallbackMediaKey: .play)
    }
    func pause() {
        issue(.pause, fallbackMediaKey: .play)
    }
    func togglePlayPause() {
        if currentBrowserURL != nil {
            mediaCommandGeneration += 1
            executeBrowserCommand(.toggle, fallbackMediaKey: .play)
        } else if appName == "Spotify" {
            mediaCommandGeneration += 1
            isPlaying.toggle()
            if isPlaying {
                positionAtStart = playbackPosition
                positionStart = Date()
                if positionTimer == nil { startPositionTimer() }
            } else {
                stopPositionTimer()
            }
            executeSpotifyCommand(.toggle, fallbackMediaKey: .play)
        } else {
            mediaCommandGeneration += 1
            if browserTargets().isEmpty {
                sendMediaKey(.play)
            } else {
                executeBrowserCommand(.toggle, fallbackMediaKey: .play)
            }
        }
    }
    func nextTrack() {
        issue(.next, fallbackMediaKey: .nextTrack)
    }
    func prevTrack() {
        issue(.previous, fallbackMediaKey: .previousTrack)
    }

    private func issue(_ command: BrowserMediaCommand, fallbackMediaKey: NX_SPECIALKEY) {
        if currentBrowserURL != nil {
            mediaCommandGeneration += 1
            if command == .play { isPlaying = true }
            if command == .pause { isPlaying = false }
            executeBrowserCommand(command, fallbackMediaKey: fallbackMediaKey)
        } else if appName == "Spotify" {
            mediaCommandGeneration += 1
            if command == .play { isPlaying = true }
            if command == .pause { isPlaying = false }
            executeSpotifyCommand(command, fallbackMediaKey: fallbackMediaKey)
        } else {
            if browserTargets().isEmpty {
                sendMediaKey(fallbackMediaKey)
            } else {
                mediaCommandGeneration += 1
                executeBrowserCommand(command, fallbackMediaKey: fallbackMediaKey)
            }
        }
    }

    private func executeSpotifyCommand(
        _ command: BrowserMediaCommand,
        fallbackMediaKey: NX_SPECIALKEY? = nil,
        position: TimeInterval? = nil
    ) {
        let action: String
        switch command {
        case .play: action = "play"
        case .pause: action = "pause"
        case .toggle: action = "playpause"
        case .next: action = "next track"
        case .previous: action = "previous track"
        case .seek:
            let seconds = max(0, position ?? 0)
            let formattedSeconds = String(
                format: "%.3f",
                locale: Locale(identifier: "en_US_POSIX"),
                seconds
            )
            action = "set player position to \(formattedSeconds)"
        case .volume:
            action = "set sound volume to \(Int((min(max(position ?? 1, 0), 1) * 100).rounded()))"
        }
        let script = "tell application \"Spotify\" to \(action)"
        browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) { [weak self] in
            if runAppleScriptDescriptor(script) != nil { return }
            if let fallbackMediaKey {
                DispatchQueue.main.async { [weak self] in self?.sendMediaKey(fallbackMediaKey) }
            }
        }
    }

    private func executeBrowserCommand(
        _ command: BrowserMediaCommand,
        fallbackMediaKey: NX_SPECIALKEY? = nil,
        position: TimeInterval? = nil
    ) {
        let matchingURL = currentBrowserURL
        let sourceTrackIdentity = currentTrackIdentity
        let sourceTrackPosition = playbackPosition
        let commandGeneration = mediaCommandGeneration
        let isTrackSkip = command == .next || command == .previous
        let preferredBundleIdentifier = currentBrowserBundleIdentifier
            ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let targets = browserTargets().sorted { lhs, rhs in
            (lhs.bundleIdentifier == preferredBundleIdentifier) && (rhs.bundleIdentifier != preferredBundleIdentifier)
        }
        let directTarget = browserTarget(bundleIdentifier: currentBrowserBundleIdentifier)
        let location = currentSourceLocation
        let usesChangingValue = command == .seek || command == .volume
        browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) { [weak self] in
            var commandSucceeded = false
            var lastCommandResult = "no-browser-target"
            // Fast path: one Apple Event to the tab we know is playing.
            if let directTarget, let location,
               let script = browserDirectScript(
                   for: directTarget,
                   location: location,
                   javascript: browserCommandJavaScript(command, position: position)
               ) {
                let result = runAppleScript(script, cache: !usesChangingValue) ?? ""
                let succeeded = result == "true"
                    || ["play-requested", "pause-requested", "paused:true", "playing:true"].contains { result.hasPrefix($0) }
                if succeeded {
                    commandSucceeded = true
                    lastCommandResult = "\(directTarget.terminologyApplication): sent|\(result)"
                }
            }
            for target in targets where !commandSucceeded {
                let script = browserCommandScript(
                    for: target,
                    matchingURL: matchingURL,
                    javascript: browserCommandJavaScript(command, position: position),
                    applyToAllMatches: command == .play || command == .pause
                )
                let result = runAppleScript(script, includeErrorDetails: true, cache: !usesChangingValue)
                    ?? "ERROR|unknown|No result returned."
                lastCommandResult = "\(target.terminologyApplication): \(result)"
                if result.hasPrefix("sent|") {
                    commandSucceeded = true
                    break
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if commandSucceeded {
                    self.mediaCommandStatus = lastCommandResult
                    if isTrackSkip {
                        self.confirmTrackSkip(
                            from: sourceTrackIdentity,
                            sourcePosition: sourceTrackPosition,
                            command: command,
                            commandGeneration: commandGeneration,
                            fallbackMediaKey: fallbackMediaKey,
                            attemptsRemaining: 4
                        )
                    } else {
                        self.refreshNowPlaying()
                    }
                } else {
                    self.mediaCommandStatus = "Control failed — \(lastCommandResult)"
                    if let fallbackMediaKey { self.sendMediaKey(fallbackMediaKey) }
                    self.refreshNowPlaying()
                }
            }
        }
    }

    private func confirmTrackSkip(
        from sourceTrackIdentity: String?,
        sourcePosition: TimeInterval,
        command: BrowserMediaCommand,
        commandGeneration: Int,
        fallbackMediaKey: NX_SPECIALKEY?,
        attemptsRemaining: Int
    ) {
        guard mediaCommandGeneration == commandGeneration,
              currentTrackIdentity == sourceTrackIdentity else { return }

        // Re-read the tab we sent the skip to; it may be a background tab.
        let directTarget = browserTarget(bundleIdentifier: currentBrowserBundleIdentifier)
        let location = currentSourceLocation
        browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) { [weak self] in
            let result: MediaQueryOutcome
            if let directTarget, let location {
                result = MediaQueryOutcome(
                    snapshot: queryBrowserSource(target: directTarget, location: location),
                    browserError: nil
                )
            } else {
                result = queryBrowserMedia(scanBackgroundTabs: false)
            }
            DispatchQueue.main.async {
                guard let self,
                      self.mediaCommandGeneration == commandGeneration,
                      self.currentTrackIdentity == sourceTrackIdentity else { return }

                if let snapshot = result.snapshot {
                    let observedIdentity = self.mediaTrackIdentity(
                        title: snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines),
                        artist: snapshot.artist,
                        album: snapshot.album,
                        url: snapshot.url
                    )
                    let trackChanged = observedIdentity != sourceTrackIdentity
                    let restartedAtBeginning = observedIdentity == sourceTrackIdentity
                        && sourcePosition > 5
                        && snapshot.position.map { $0 <= 5 } == true
                    if trackChanged || restartedAtBeginning {
                        self.applyMediaSnapshot(snapshot)
                        self.mediaCommandStatus = "Track skip confirmed"
                        return
                    }
                }

                guard attemptsRemaining > 1 else {
                    if let fallbackMediaKey { self.sendMediaKey(fallbackMediaKey) }
                    self.refreshNowPlaying(queueIfBusy: true)
                    return
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.confirmTrackSkip(
                        from: sourceTrackIdentity,
                        sourcePosition: sourcePosition,
                        command: command,
                        commandGeneration: commandGeneration,
                        fallbackMediaKey: fallbackMediaKey,
                        attemptsRemaining: attemptsRemaining - 1
                    )
                }
            }
        }
    }

    private func sendMediaKey(_ key: NX_SPECIALKEY) {
        // Use CGEvent to post media key events — public API via CoreGraphics
        func postKey(_ down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key.rawValue << 16) | (down ? 0xa00 : 0xb00))
            if let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) {
                // Post at the HID tap so macOS routes the command through its
                // global Now Playing/media-key handling to the active player.
                ev.cgEvent?.post(tap: .cghidEventTap)
            }
        }
        postKey(true)
        postKey(false)
    }

    // MARK: - Volume of the playing source

    /// Sets the playing player's own volume (Spotify, or the browser tab), leaving
    /// the Mac's volume and other apps alone. Rapid slider moves are coalesced:
    /// one command is in flight at a time and only the latest level is sent next.
    func setSourceVolume(_ level: Double) {
        guard sourceVolume != nil else { return }
        let clamped = min(max(level, 0), 1)
        sourceVolume = clamped
        lastVolumeChangeAt = Date()
        pendingVolume = clamped
        sendPendingVolume()
    }

    private func sendPendingVolume() {
        guard !volumeCommandInFlight, let level = pendingVolume else { return }
        pendingVolume = nil

        if let url = currentBrowserURL {
            let source = currentBrowserBundleIdentifier
            let directTarget = browserTarget(bundleIdentifier: source)
            let location = currentSourceLocation
            let targets = browserTargets()
                .filter { !$0.bundleIdentifier.hasPrefix("com.google.Chrome.app.") }
                .sorted { ($0.bundleIdentifier == source) && ($1.bundleIdentifier != source) }
            volumeCommandInFlight = true
            let javascript = volumeJavaScript(level)
            browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) { [weak self] in
                // One Apple Event straight to the known tab; search only as a fallback.
                if let directTarget, let location,
                   let script = browserDirectScript(for: directTarget, location: location, javascript: javascript),
                   runAppleScript(script, cache: false) == "true" {
                    // Done.
                } else {
                    for target in targets {
                        let result = runAppleScript(
                            browserCommandScript(for: target, matchingURL: url, javascript: javascript),
                            includeErrorDetails: true,
                            cache: false
                        ) ?? ""
                        if result.hasPrefix("sent|") { break }
                    }
                }
                DispatchQueue.main.async {
                    self?.volumeCommandInFlight = false
                    self?.lastVolumeChangeAt = Date()
                    self?.sendPendingVolume()
                }
            }
        } else if appName == "Spotify" {
            let script = "tell application \"Spotify\" to set sound volume to \(Int((level * 100).rounded()))"
            volumeCommandInFlight = true
            browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) { [weak self] in
                _ = runAppleScriptDescriptor(script)
                DispatchQueue.main.async {
                    self?.volumeCommandInFlight = false
                    self?.lastVolumeChangeAt = Date()
                    self?.sendPendingVolume()
                }
            }
        }
    }

    // MARK: - Seek
    func seek(to position: TimeInterval) {
        guard trackDuration > 0 else { return }
        let target = min(max(position, 0), trackDuration)
        mediaCommandGeneration += 1
        playbackPosition = target
        positionAtStart = target
        positionStart = isPlaying ? Date() : nil

        if currentBrowserURL != nil {
            executeBrowserCommand(.seek, position: target)
        } else if appName == "Spotify" {
            executeSpotifyCommand(.seek, position: target)
        }
    }

    func openCurrentMedia() {
        if let currentBrowserURL, let mediaURL = URL(string: currentBrowserURL) {
            let preferredBundleIdentifier = preferredOpenApplicationBundleIdentifier(for: mediaURL)
                ?? currentBrowserBundleIdentifier

            // Send URLs for installed native players straight to that player.
            // YouTube Music is a Chrome web app, so it is handled as a browser target below.
            if let preferredBundleIdentifier,
               preferredBundleIdentifier != youtubeMusicAppBundleIdentifier,
               (preferredBundleIdentifier == spotifyBundleIdentifier ||
                preferredBundleIdentifier == appleMusicBundleIdentifier) {
                if !open(mediaURL, inRunningApplicationWithBundleIdentifier: preferredBundleIdentifier) {
                    NSWorkspace.shared.open(mediaURL)
                }
                return
            }

            // Web-app shims can't be scripted (their scripts don't compile), so ask
            // the real browsers and bring the web app forward when that's where it is.
            let webApps = runningWebAppBundleIdentifiers(for: mediaURL)
            let sourceBundleIdentifier = currentBrowserBundleIdentifier
            let targets = browserTargets()
                .filter { !$0.bundleIdentifier.hasPrefix("com.google.Chrome.app.") }
                .sorted { lhs, rhs in
                    (lhs.bundleIdentifier == sourceBundleIdentifier) && (rhs.bundleIdentifier != sourceBundleIdentifier)
                }
            browserAutomationQueue.async(qos: .userInitiated, flags: .enforceQoS) {
                var hiddenMatchBundleIdentifier: String?
                for target in targets {
                    let result = runAppleScript(browserFocusScript(for: target, matchingURL: currentBrowserURL))
                    if result == "visible" { return }
                    if result == "hidden", hiddenMatchBundleIdentifier == nil {
                        hiddenMatchBundleIdentifier = target.bundleIdentifier
                    }
                }
                DispatchQueue.main.async {
                    // The tab lives in a web app's window (or the browser is hidden):
                    // show that app rather than opening the link again.
                    if let webApp = webApps.first, bringRunningAppForward(bundleIdentifier: webApp) { return }
                    if let browser = hiddenMatchBundleIdentifier, bringRunningAppForward(bundleIdentifier: browser) { return }
                    // Nothing has it open any more: open the link.
                    if let preferredBundleIdentifier,
                       !preferredBundleIdentifier.hasPrefix("com.google.Chrome.app."),
                       open(mediaURL, inRunningApplicationWithBundleIdentifier: preferredBundleIdentifier) {
                        return
                    }
                    NSWorkspace.shared.open(mediaURL)
                }
            }
            return
        }

        if appName == "Spotify" {
            _ = bringRunningAppForward(bundleIdentifier: spotifyBundleIdentifier)
        }
    }
}

// NX_SPECIALKEY raw values
enum NX_SPECIALKEY: Int {
    case play = 16
    case nextTrack = 17
    case previousTrack = 18
}
