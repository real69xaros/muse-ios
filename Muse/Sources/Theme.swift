import SwiftUI
import UIKit

/// App colours. The two accent colours come from the chosen theme (same presets as the desktop
/// and Android apps, synced through the account); "tint" mixes the accent into the backgrounds.
enum Theme {
    static var pref = ThemePref()

    static let presets: [(id: String, name: String, a1: String, a2: String)] = [
        ("muse", "Muse", "#965CD6", "#F07062"),
        ("ocean", "Ωκεανός", "#2F80ED", "#56CCF2"),
        ("emerald", "Σμαράγδι", "#11998E", "#38EF7D"),
        ("sunset", "Ηλιοβασίλεμα", "#FF512F", "#F09819"),
        ("rose", "Τριαντάφυλλο", "#EC008C", "#FC6767"),
        ("aurora", "Σέλας", "#7F00FF", "#00C9A7"),
        ("gold", "Χρυσό", "#F7971E", "#FFD200"),
        ("crimson", "Βυσσινί", "#CB2D3E", "#EF473A"),
        ("midnight", "Μεσάνυχτα", "#4776E6", "#8E54E9"),
        ("mint", "Μέντα", "#00B09B", "#96C93D"),
        ("candy", "Καραμέλα", "#FF6CAB", "#7366FF"),
        ("mono", "Μονόχρωμο", "#9E9E9E", "#F5F5F5"),
    ]

    static var accent: Color { Color(hex: pref.a1) }
    static var accent2: Color { Color(hex: pref.a2) }
    static var bg: Color { pref.tint ? mix("#121016", pref.a1, 0.10) : Color(hex: "#121016") }
    static var card: Color { pref.tint ? mix("#1D1A24", pref.a1, 0.10) : Color(hex: "#1D1A24") }
    static var card2: Color { pref.tint ? mix("#2A2633", pref.a1, 0.12) : Color(hex: "#2A2633") }
    static let text = Color.white
    static let muted = Color(white: 0.66)
    static var gradient: LinearGradient { LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing) }

    private static func mix(_ a: String, _ b: String, _ t: Double) -> Color {
        let x = rgb(a), y = rgb(b)
        return Color(red: x.0 + (y.0 - x.0) * t, green: x.1 + (y.1 - x.1) * t, blue: x.2 + (y.2 - x.2) * t)
    }
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x965CD6
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// Hue of a hex colour in degrees (0..360) — for the custom accent sliders.
    static func hue(of hex: String) -> Double {
        let (r, g, b) = rgb(hex)
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0.0001 else { return 0 }
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }

    /// Hex for a hue (degrees) with fixed saturation / lightness — same mapping as the PC + Android.
    static func hex(hue: Double, s: Double = 0.68, l: Double = 0.6) -> String {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func ch(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        let r = Int((ch(h + 1.0 / 3) * 255).rounded())
        let g = Int((ch(h) * 255).rounded())
        let b = Int((ch(h - 1.0 / 3) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x965CD6
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Stable colour for things without a cover (placeholder gradients).
func seedColor(_ seed: String) -> Color {
    var h: UInt64 = 1469598103934665603
    for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.62)
}

/* ---------------- images ---------------- */

/// Memory + disk cached image loading (covers are fetched once, then come from the cache).
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let memory = NSCache<NSURL, UIImage>()
    /// Latest image per cover path (any size): shown while a bigger size loads.
    private let byPath = NSCache<NSString, UIImage>()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    init() {
        memory.countLimit = 400
        byPath.countLimit = 400
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    /// Settings → "Clear image cache": drops every memory-cached cover and the URL cache on disk.
    func clear() {
        memory.removeAllObjects()
        byPath.removeAllObjects()
        lock.withLock { inflight.removeAll() }
        URLCache.shared.removeAllCachedResponses()
    }

    func anyCached(_ path: String?) -> UIImage? {
        guard let path, !path.isEmpty else { return nil }
        return byPath.object(forKey: path as NSString)
    }

    /// Loads a cover. One download per URL even if many views ask; the download keeps going when the
    /// view that asked goes away (e.g. the player opening), and is retried when it fails.
    func image(_ url: URL, path: String? = nil) async -> UIImage? {
        if let m = cached(url) { return m }
        let task: Task<UIImage?, Never> = lock.withLock {
            if let t = inflight[url] { return t }
            let t = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
                await self?.fetch(url, path: path)
            }
            inflight[url] = t
            return t
        }
        let img = await task.value
        lock.withLock { inflight[url] = nil }
        return img
    }

    private func fetch(_ url: URL, path: String?) async -> UIImage? {
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000) }
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.cachePolicy = attempt == 0 ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
            guard let (data, resp) = try? await API.shared.session.data(for: req) else { continue }
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
                if h.statusCode == 404 { return nil }
                continue
            }
            guard let img = UIImage(data: data) else { continue }
            let out = img.preparingForDisplay() ?? img
            memory.setObject(out, forKey: url as NSURL)
            if let path, !path.isEmpty { byPath.setObject(out, forKey: path as NSString) }
            return out
        }
        return nil
    }
}

extension UIImage {
    /// Average colour, for the now-playing background.
    var averageColor: Color? {
        guard let cg = cgImage else { return nil }
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0, g = 0, b = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            r += Int(px[i])
            g += Int(px[i + 1])
            b += Int(px[i + 2])
        }
        let n = Double(w * h) * 255
        return Color(red: Double(r) / n, green: Double(g) / n, blue: Double(b) / n)
    }
}

struct Cover: View {
    let path: String?
    let seed: String
    var size: CGFloat
    var corner: CGFloat = 6
    var circle = false
    var loadSize: Int? = nil

    @State private var image: UIImage?

    private var url: URL? { API.shared.coverURL(path, size: loadSize ?? max(96, Int(size * UIScreen.main.scale))) }

    var body: some View {
        // a cover already in the memory cache shows in the first frame (no placeholder flash when
        // rows scroll back in); the task below only runs the network / decode for new ones
        let u = url
        let shown = u.flatMap { ImageLoader.shared.cached($0) } ?? image ?? ImageLoader.shared.anyCached(path)
        ZStack {
            if let image = shown {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [seedColor(seed).opacity(0.95), seedColor(seed + "x").opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: circle ? "person.fill" : "music.note").font(.system(size: size * 0.32, weight: .semibold)).foregroundColor(.white.opacity(0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: circle ? size / 2 : corner, style: .continuous))
        .task(id: u) {
            guard let url = u else { image = nil; return }
            if let c = ImageLoader.shared.cached(url) {
                image = c
                return
            }
            if let img = await ImageLoader.shared.image(url, path: path) { image = img }
        }
    }
}

/// Generated cover of a "Made by Muse" chart: gradient + logo + title.
struct ChartArt: View {
    let p: Playlist
    var size: CGFloat

    var body: some View {
        let c1 = p.colors.first.map { Color(hex: $0) } ?? Theme.accent
        let c2 = p.colors.dropFirst().first.map { Color(hex: $0) } ?? Theme.accent2
        let title = chartTitle(p)
        let longest: Int = max(1, title.components(separatedBy: " ").map { (w: String) -> Int in w.count }.max() ?? 1)
        let fs = min(size * 0.15, size * 0.8 / (CGFloat(longest) * 0.62))
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [c1, c2], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image("Logo").resizable().scaledToFit().frame(width: size * 0.18).padding(size * 0.08).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(title).font(.system(size: max(8, fs), weight: .heavy)).foregroundColor(.white).lineLimit(3).padding(size * 0.08)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous))
    }
}

/// Split cover from the two Blend users' profile pictures.
struct BlendArt: View {
    let users: [BlendUser]
    var size: CGFloat
    var corner: CGFloat = 6

    var body: some View {
        let a = users.first
        let b = users.dropFirst().first
        HStack(spacing: 2) {
            blendHalf(a, seed: (a?.id).flatMap { $0.isEmpty ? nil : $0 } ?? "a")
            blendHalf(b, seed: (b?.id).flatMap { $0.isEmpty ? nil : $0 } ?? "b")
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, corner > 0 ? corner : size * 0.05), style: .continuous))
    }

    @ViewBuilder
    private func blendHalf(_ u: BlendUser?, seed: String) -> some View {
        ZStack {
            LinearGradient(colors: [seedColor(seed), seedColor(seed + "x")], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let name = u?.name, !name.isEmpty {
                Text(initials(name)).font(.system(size: size * 0.18, weight: .bold)).foregroundColor(.white)
            }
            if let path = u?.avatarUrl, !path.isEmpty {
                Cover(path: path, seed: seed, size: size, corner: 0)
                    .frame(width: size, height: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

struct PlaylistArt: View {
    @EnvironmentObject var store: Store
    let p: Playlist
    var size: CGFloat

    var body: some View {
        if p.blend {
            BlendArt(users: p.users, size: size)
        } else if p.muse {
            ChartArt(p: p, size: size)
        } else {
            Cover(path: store.playlistCover(p), seed: p.id, size: size)
        }
    }
}

struct LikedArt: View {
    var size: CGFloat
    var body: some View {
        LinearGradient(colors: [Color(red: 0.31, green: 0.17, blue: 0.85), Color(red: 0.94, green: 0.67, blue: 0.99)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Image(systemName: "heart.fill").font(.system(size: size * 0.38)).foregroundColor(.white))
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/* ---------------- buttons ---------------- */

struct PlayFab: View {
    var playing: Bool
    var size: CGFloat = 52
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.gradient))
                .shadow(color: Theme.accent.opacity(0.4), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

struct Chip: View {
    let title: String
    var on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(on ? .black : .white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(on ? Color.white : Theme.card2))
        }
        .buttonStyle(.plain)
    }
}

/// Leaves room for the mini player at the bottom of scrolling screens.
struct PlayerInset: ViewModifier {
    @EnvironmentObject var player: Player
    func body(content: Content) -> some View {
        if Native.glass {
            content
        } else {
            content.safeAreaInset(edge: .bottom) { Color.clear.frame(height: (player.index != nil ? 70 : 0) + (player.jamOn ? 48 : 0)) }
        }
    }
}

extension View {
    func playerInset() -> some View { modifier(PlayerInset()) }
}
