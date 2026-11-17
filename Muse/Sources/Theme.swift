import SwiftUI
import UIKit

enum Theme {
    static let bg = Color(hex: "#121016")
    static let card = Color(hex: "#1D1A24")
    static let card2 = Color(hex: "#2A2633")
    static let text = Color.white
    static let muted = Color(white: 0.66)
    static let accent = Color(hex: "#965CD6")
    static let accent2 = Color(hex: "#F07062")
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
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

    init() { memory.countLimit = 400 }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(_ url: URL) async -> UIImage? {
        if let m = cached(url) { return m }
        var req = URLRequest(url: url)
        req.cachePolicy = .returnCacheDataElseLoad
        guard let res = try? await API.shared.session.data(for: req), let img = UIImage(data: res.0) else { return nil }
        let out = img.preparingForDisplay() ?? img
        memory.setObject(out, forKey: url as NSURL)
        return out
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
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [seedColor(seed).opacity(0.95), seedColor(seed + "x").opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: circle ? "person.fill" : "music.note").font(.system(size: size * 0.32, weight: .semibold)).foregroundColor(.white.opacity(0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: circle ? size / 2 : corner, style: .continuous))
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = ImageLoader.shared.cached(url) {
                image = c
                return
            }
            image = await ImageLoader.shared.image(url)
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

struct PlaylistArt: View {
    @EnvironmentObject var store: Store
    let p: Playlist
    var size: CGFloat

    var body: some View {
        if p.muse {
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
        content.safeAreaInset(edge: .bottom) { Color.clear.frame(height: player.index != nil ? 70 : 0) }
    }
}

extension View {
    func playerInset() -> some View { modifier(PlayerInset()) }
}
