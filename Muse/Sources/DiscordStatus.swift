import Foundation

/// Discord status ("Listening to …") from the iPhone, through the Discord Social SDK and the
/// Discord account linked in Settings (the server hands out the token). The Discord app is not needed.
@MainActor
enum DiscordStatus {
    private static var started = false
    private static var lastKey = ""

    /// New or refreshed token for the linked account.
    static func setToken(appId: UInt64, token: String) {
        if !started {
            muse_dc_start(appId)
            started = true
        }
        token.withCString { muse_dc_token($0) }
        lastKey = "" // send the current song again once connected
    }

    static var active: Bool { started }

    static func show(_ t: Track, playing: Bool, position: Double, duration: Double) {
        guard started else { return }
        let now = Int64(Date().timeIntervalSince1970)
        let start: Int64 = playing ? now - Int64(position) : 0
        let end: Int64 = playing && duration > 0 ? start + Int64(duration) : 0
        // a few seconds of drift is not worth an update
        let key = "\(t.id)|\(playing)|\(start / 5)"
        if key == lastKey { return }
        lastKey = key
        let cover = t.publicCoverUrl.map { API.shared.urlString($0) } ?? ""
        let logo = API.base + "/app/logo.png?v=2"
        let artist = (t.artistList.first ?? t.artist).trimmingCharacters(in: .whitespaces).lowercased()
        // usemuse.space/t/… and /ar/… show rich embeds and open the app
        let songUrl = MuseLink.track(t.id).webURL.absoluteString
        let artistUrl = MuseLink.forArtist(named: artist).webURL.absoluteString
        t.title.withCString { ti in
            t.artist.withCString { ar in
                t.album.withCString { al in
                    cover.withCString { co in
                        logo.withCString { lo in
                            songUrl.withCString { su in
                                artistUrl.withCString { au in
                                    muse_dc_set(ti, ar, al, co, lo, su, au, start, end, playing ? 0 : 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    static func clear() {
        guard started, !lastKey.isEmpty else { return }
        lastKey = ""
        muse_dc_clear()
    }
}
