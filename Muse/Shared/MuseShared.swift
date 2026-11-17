import Foundation

/// What the app shares with its widgets, through the App Group container
/// (compiled into both the app and the widget extension).
enum MuseShared {
    static let defaultGroup = "group.space.usemuse.muse"

    /// AltStore / Sideloadly may rename the App Group when they sign the app; AltStore writes
    /// the real name into Info.plist as "ALTAppGroups". The widget reads the app's Info.plist too.
    static var groups: [String] {
        var out: [String] = []
        if let g = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { out += g }
        let appPlist = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        if let d = NSDictionary(contentsOf: appPlist), let g = d["ALTAppGroups"] as? [String] { out += g }
        out.append(defaultGroup)
        return out
    }

    static var container: URL? {
        for g in groups {
            if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return u }
        }
        return nil
    }

    struct NowPlaying: Codable, Equatable {
        var title: String
        var artist: String
        var playing: Bool
        var trackId: String
        var a1: String
        var a2: String
        var lang: String?
    }

    static var coverURL: URL? { container?.appendingPathComponent("widget-cover.jpg") }
    private static var stateURL: URL? { container?.appendingPathComponent("widget-nowplaying.json") }

    static func read() -> NowPlaying? {
        guard let u = stateURL, let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(NowPlaying.self, from: d)
    }

    static func write(_ n: NowPlaying?) {
        guard let u = stateURL else { return }
        if let n, let d = try? JSONEncoder().encode(n) {
            try? d.write(to: u, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: u)
        }
    }
}
