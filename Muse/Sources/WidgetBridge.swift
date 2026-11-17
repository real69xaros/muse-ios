import UIKit
import WidgetKit

/// Keeps the home / lock screen widgets in step with the player.
@MainActor
enum WidgetBridge {
    /// The app's player, for the widget buttons (see PlaybackIntents.swift).
    static var player: Player?
    private static var last: MuseShared.NowPlaying?
    private static var coverFor: String?

    static func publish(title: String, artist: String, playing: Bool, coverPath: String?, trackId: String) {
        let n = MuseShared.NowPlaying(title: title, artist: artist, playing: playing, trackId: trackId, a1: Theme.pref.a1, a2: Theme.pref.a2, lang: L10n.lang)
        guard n != last else { return }
        last = n
        MuseShared.write(n)
        if coverFor != trackId {
            coverFor = trackId
            Task {
                guard let url = API.shared.coverURL(coverPath, size: 300), let img = await ImageLoader.shared.image(url),
                      let data = img.jpegData(compressionQuality: 0.85), let dest = MuseShared.coverURL, coverFor == trackId
                else { return }
                try? data.write(to: dest, options: .atomic)
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clear() {
        guard last != nil else { return }
        last = nil
        coverFor = nil
        MuseShared.write(nil)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
