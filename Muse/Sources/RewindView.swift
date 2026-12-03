import SwiftUI
import UIKit
import CoreText

/* ---------------- Muse Rewind: the year in music, as stories ---------------- */

extension Store {
    /// Rewind Y covers 1 December of Y-1 up to 30 November of Y and comes out on 1 December Y
    /// (the server's period=rewind). Until then the latest one out is last year's.
    static func rewindYear(_ d: Date = Date()) -> Int {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        let y = c.year ?? 2026
        return c.month == 12 ? y : y - 1
    }

    /// Everyone sees Rewind during December (1 Dec - 1 Jan), every year; the owner's account always (for testing).
    var rewindEnabled: Bool {
        guard let u = user else { return false }
        if Calendar.current.component(.month, from: Date()) == 12 { return true }
        return u.email.trimmingCharacters(in: .whitespaces).lowercased() == "owner@usemuse.space"
    }
}

/// GET /me/stats?period=year&year=… (the server's Wrapped-style statistics).
struct RewindStats: Decodable {
    struct Totals: Decodable {
        var minutes: Double = 0
        var streams: Int = 0
        var skips: Int = 0
        var uniqueTracks: Int = 0
        var uniqueArtists: Int = 0
        var daysListened: Int = 0
    }
    struct Song: Decodable, Hashable {
        var id: String?
        var title: String?
        var artist: String?
        var album: String?
        var streams: Int?
        var minutes: Double?
        var coverUrl: String?
        var date: String?
    }
    struct Named: Decodable, Hashable {
        var name: String?
        var title: String?
        var artist: String?
        var streams: Int?
        var minutes: Double?
        var share: Double?
        var coverUrl: String?
        var label: String { name ?? title ?? "" }
    }
    struct Streak: Decodable {
        var longest: Int = 0
        var longestFrom: String?
        var longestTo: String?
        var current: Int = 0
    }
    struct Day: Decodable {
        var date: String
        var streams: Int = 0
        var minutes: Double = 0
    }

    var totals = Totals()
    var topTracks: [Song] = []
    var topArtists: [Named] = []
    var topAlbums: [Named] = []
    var topGenres: [Named] = []
    var streak = Streak()
    var topDay: Day?
    var firstStream: Song?
    var peakHour: Int?
    var minutesByHour: [Double] = []
    var minutesByWeekday: [Double] = []
    var minutesByMonth: [Double] = []

    enum CodingKeys: String, CodingKey {
        case totals, topTracks, topArtists, topAlbums, topGenres, streak, topDay, firstStream, peakHour, minutesByHour, minutesByWeekday, minutesByMonth
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        totals = (try? c.decode(Totals.self, forKey: .totals)) ?? Totals()
        topTracks = (try? c.decode([Song].self, forKey: .topTracks)) ?? []
        topArtists = (try? c.decode([Named].self, forKey: .topArtists)) ?? []
        topAlbums = (try? c.decode([Named].self, forKey: .topAlbums)) ?? []
        topGenres = (try? c.decode([Named].self, forKey: .topGenres)) ?? []
        streak = (try? c.decode(Streak.self, forKey: .streak)) ?? Streak()
        topDay = try? c.decode(Day.self, forKey: .topDay)
        firstStream = try? c.decode(Song.self, forKey: .firstStream)
        peakHour = try? c.decode(Int.self, forKey: .peakHour)
        minutesByHour = (try? c.decode([Double].self, forKey: .minutesByHour)) ?? []
        minutesByWeekday = (try? c.decode([Double].self, forKey: .minutesByWeekday)) ?? []
        minutesByMonth = (try? c.decode([Double].self, forKey: .minutesByMonth)) ?? []
    }
}

extension RewindStats.Totals {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        minutes = (try? c.decode(Double.self, forKey: .minutes)) ?? 0
        streams = (try? c.decode(Int.self, forKey: .streams)) ?? 0
        skips = (try? c.decode(Int.self, forKey: .skips)) ?? 0
        uniqueTracks = (try? c.decode(Int.self, forKey: .uniqueTracks)) ?? 0
        uniqueArtists = (try? c.decode(Int.self, forKey: .uniqueArtists)) ?? 0
        daysListened = (try? c.decode(Int.self, forKey: .daysListened)) ?? 0
    }
    private enum K: String, CodingKey { case minutes, streams, skips, uniqueTracks, uniqueArtists, daysListened }
}

/* ---------------- helpers ---------------- */

private enum RW {
    static let weekdays = ["Δευτέρα", "Τρίτη", "Τετάρτη", "Πέμπτη", "Παρασκευή", "Σάββατο", "Κυριακή"]
    static let months = ["Ιανουάριος", "Φεβρουάριος", "Μάρτιος", "Απρίλιος", "Μάιος", "Ιούνιος", "Ιούλιος", "Αύγουστος", "Σεπτέμβριος", "Οκτώβριος", "Νοέμβριος", "Δεκέμβριος"]

    static func num(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "el_GR")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// "2026-03-14" → "14 Μαρτίου"
    static func day(_ iso: String?) -> String {
        guard let iso else { return "" }
        let p = DateFormatter()
        p.dateFormat = "yyyy-MM-dd"
        p.timeZone = TimeZone(identifier: "UTC")
        guard let d = p.date(from: iso) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "el_GR")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMMM"
        return f.string(from: d)
    }

    static func hour(_ h: Int) -> String { String(format: "%02d:00", h) }

    /// Deterministic 0..1 noise (same as the PC app).
    static func rand(_ seed: Int, _ i: Int, _ k: Int) -> Double {
        var x = UInt32(truncatingIfNeeded: seed) &* 0x9E37_79B1 ^ UInt32(truncatingIfNeeded: i) &* 0x85EB_CA77 ^ UInt32(truncatingIfNeeded: k) &* 0xC2B2_AE3D ^ 0x2545_F491
        x ^= x >> 15
        x = x &* 0x2C1B_3C6D
        x ^= x >> 12
        x = x &* 0x297A_2D39
        x ^= x >> 15
        return Double(x & 0xFF_FFFF) / 16_777_216.0
    }
}

/// Rewind's artwork (bundled WebP) and font (Manrope).
enum RWArt {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ name: String) -> UIImage? {
        if let i = cache.object(forKey: name as NSString) { return i }
        guard let p = Bundle.main.path(forResource: name, ofType: "webp"), let i = UIImage(contentsOfFile: p) else { return nil }
        cache.setObject(i, forKey: name as NSString)
        return i
    }

    static let fontsRegistered: Bool = {
        for n in ["Manrope-ExtraBold", "Manrope-Bold", "Manrope-SemiBold", "Manrope-Medium"] {
            if let u = Bundle.main.url(forResource: n, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
            }
        }
        return true
    }()
}

private enum RWWeight: String {
    case extraBold = "Manrope-ExtraBold", bold = "Manrope-Bold", semi = "Manrope-SemiBold", medium = "Manrope-Medium"
}

private func rwFont(_ size: CGFloat, _ w: RWWeight = .extraBold) -> Font {
    _ = RWArt.fontsRegistered
    return .custom(w.rawValue, fixedSize: size)
}

/// Rewind text: Manrope, tighter tracking on big type, wraps instead of being cut.
private func RT(_ s: String, _ size: CGFloat, _ w: RWWeight = .extraBold, color: Color = .white, lines: Int = 3) -> some View {
    Text(s)
        .font(rwFont(size, w))
        .kerning(size >= 40 ? -0.035 * size : (size >= 22 ? -0.015 * size : 0))
        .foregroundColor(color)
        .lineLimit(lines)
        .minimumScaleFactor(0.6)
}

private let easeA = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.76)

/// A number that counts up when it appears.
private struct CountUp: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(RW.num(Int(value.rounded()))) }
}

/* ---------------- look: art, sparkles, motion ---------------- */

private enum RewindPage: Int, Hashable {
    case intro, minutes, first, genres, topArtist, artists, topSong, songs, albums, habits, days, persona, summary

    var art: String { String(format: "rw_%02d", rawValue + 1) }

    var accent: Color {
        let a = ["#FF5EC4", "#FF9A2E", "#2CE3FF", "#9EE85A", "#FF3B9A", "#F3A8DC", "#5CF595", "#FFD447", "#66BEFF", "#8B6BFF", "#FF6A3D", "#F07062", "#965CD6"]
        return Color(hex: a[rawValue])
    }
}

/// The story's artwork: zooms in as it opens, then drifts slowly (Ken Burns), under a veil that keeps text readable.
private struct RewindArt: View {
    let page: RewindPage
    @State private var start = Date()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(hex: "#07060B")
                if let ui = RWArt.image(page.art) {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSince(start)
                        let k = (sin(t / 8 - 1.57) + 1) / 2
                        let e = 1 - pow(1 - min(max(t / 1.8, 0), 1), 4)
                        Image(uiImage: ui)
                            .resizable()
                            .scaledToFill()
                            .frame(width: g.size.width, height: g.size.height)
                            .scaleEffect(CGFloat(1.06 + 0.07 * k + (1 - e) * 0.22))
                            .offset(x: CGFloat(k - 0.5) * g.size.width * 0.035, y: CGFloat(0.5 - k) * g.size.height * 0.02 + CGFloat(1 - e) * 40)
                            .opacity(0.25 + 0.75 * e)
                    }
                }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.62), location: 0),
                        .init(color: .black.opacity(0.28), location: 0.2),
                        .init(color: .black.opacity(0.34), location: 0.55),
                        .init(color: .black.opacity(0.78), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Twinkling four-point stars drifting up; they pop in one by one when the story opens.
private struct Sparkles: View {
    let accent: Color
    let seed: Int
    var count = 20
    var scale: CGFloat = 1
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSince(start)
                for i in 0..<count {
                    let x = RW.rand(seed, i, 0)
                    let y0 = RW.rand(seed, i, 1)
                    let sz = 1.6 + RW.rand(seed, i, 2) * RW.rand(seed, i, 3) * 4.4
                    let phase = RW.rand(seed, i, 4)
                    let speed = 0.35 + RW.rand(seed, i, 5) * 0.8
                    let tinted = RW.rand(seed, i, 6) < 0.34
                    let delay = RW.rand(seed, i, 7) * 1.4
                    let born = min(max((t - delay) / 0.6, 0), 1)
                    if born <= 0 { continue }
                    let pop = 1 - pow(1 - born, 3)
                    let tw = 0.5 + 0.5 * sin((t * speed + phase) * 2 * .pi)
                    let a = (0.15 + 0.65 * tw * tw) * pop
                    var y = (y0 - t * 0.006 * speed).truncatingRemainder(dividingBy: 1)
                    if y < 0 { y += 1 }
                    let c = CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height)
                    let grow: Double = born < 1 ? 0.4 + 1.1 * pop : 1
                    let r: CGFloat = CGFloat(sz) * scale * CGFloat(0.65 + 0.35 * tw) * CGFloat(grow)
                    let col = tinted ? accent : Color.white
                    let g: CGFloat = r * 2.6
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: c.x - g, y: c.y - g, width: g * 2, height: g * 2)),
                        with: .radialGradient(Gradient(colors: [col.opacity(a * 0.35), .clear]), center: c, startRadius: 0, endRadius: g)
                    )
                    var star = Path()
                    star.move(to: CGPoint(x: c.x, y: c.y - r))
                    star.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
                    star.closeSubpath()
                    ctx.fill(star, with: .color(col.opacity(a)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Flies content into place: grows, sharpens and slides in (from below, or from the side).
private struct Rise: ViewModifier {
    let shown: Bool
    let delay: Double
    var dx: CGFloat = 0
    var dy: CGFloat = 26
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.9)
            .blur(radius: shown ? 0 : 8)
            .offset(x: shown ? 0 : dx, y: shown ? 0 : dy)
            .animation(easeA.delay(delay), value: shown)
    }
}

/// Keeps something gently floating once it has landed.
private struct Floaty: ViewModifier {
    var amp: CGFloat = 7
    var period: Double = 3.4
    var tilt: Double = 2
    @State private var up = false
    func body(content: Content) -> some View {
        content
            .offset(y: up ? -amp : amp)
            .rotationEffect(.degrees(up ? -tilt : tilt))
            .onAppear { withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true)) { up = true } }
    }
}

/// Soft breathing glow behind a hero element.
private struct Glow: View {
    let color: Color
    let size: CGFloat
    @State private var on = false
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, .clear], center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .scaleEffect(on ? 1.1 : 0.75)
            .opacity(0.55)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { on = true } }
    }
}

/* ---------------- stories ---------------- */

struct RewindView: View {
    let year: Int
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss

    @State private var stats: RewindStats?
    @State private var failed = false
    @State private var index = 0
    @State private var progress: Double = 0
    @State private var paused = false

    private let seconds = 7.5

    private var pages: [RewindPage] {
        guard let s = stats, s.totals.streams > 0 else { return [] }
        var p: [RewindPage] = [.intro, .minutes]
        if s.firstStream?.title != nil { p.append(.first) }
        if !s.topGenres.isEmpty { p.append(.genres) }
        if !s.topArtists.isEmpty { p += [.topArtist, .artists] }
        if !s.topTracks.isEmpty { p += [.topSong, .songs] }
        if !s.topAlbums.isEmpty { p.append(.albums) }
        if s.peakHour != nil { p.append(.habits) }
        if s.topDay != nil || s.streak.longest > 1 { p.append(.days) }
        p += [.persona, .summary]
        return p
    }

    var body: some View {
        ZStack {
            if let s = stats, !pages.isEmpty {
                let page = pages[min(index, pages.count - 1)]
                ZStack {
                    RewindArt(page: page)
                    Sparkles(accent: page.accent, seed: index + 3)
                }
                .id("bg\(index)")
                .transition(.opacity)
                RewindPageView(page: page, stats: s, year: year, playTop: playTop)
                    .id(index)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity.combined(with: .offset(x: -24))))
                    .padding(.top, 70)
                    .padding(.bottom, 30)
                tapZones
                chrome(accent: page.accent)
            } else {
                RewindArt(page: .intro)
                Sparkles(accent: RewindPage.intro.accent, seed: 1)
                VStack(spacing: 16) {
                    if failed || stats != nil {
                        RT(failed ? "Δεν φόρτωσε το Rewind" : "Άκου λίγη ακόμα μουσική και ξαναέλα", 22).multilineTextAlignment(.center)
                        Button("Κλείσιμο") { dismiss() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                    } else {
                        ProgressView().tint(.white).scaleEffect(1.4)
                        RT("Ετοιμάζουμε τη χρονιά σου…", 17, .semi)
                    }
                }
                .foregroundColor(.white)
                .padding(30)
            }
        }
        .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.42), value: index)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await load() }
        .task(id: "\(index)-\(pages.count)") { await runTimer() }
    }

    private func load() async {
        do {
            let s: RewindStats = try await API.shared.get("/me/stats?period=rewind&year=\(year)")
            withAnimation { stats = s }
        } catch {
            failed = true
        }
    }

    /// The bar at the top fills up; at the end the next story comes.
    private func runTimer() async {
        guard !pages.isEmpty else { return }
        progress = 0
        let step = 0.05
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
            if Task.isCancelled { return }
            if paused { continue }
            progress = min(1, progress + step / seconds)
            if progress >= 1 {
                if index < pages.count - 1 { index += 1 }
                return
            }
        }
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if index > 0 { index -= 1 } else { progress = 0 } }
                .frame(maxWidth: .infinity)
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if index < pages.count - 1 { index += 1 } }
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
        }
        .padding(.top, 90)
        .padding(.bottom, 120)
        // hold anywhere = pause, let go = carry on
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in paused = true }.onEnded { _ in paused = false })
    }

    private func chrome(accent: Color) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(0..<pages.count, id: \.self) { i in
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                Capsule().fill(i == index ? accent : Color.white)
                                    .frame(width: g.size.width * (i < index ? 1 : (i == index ? progress : 0)))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                Image("Logo").resizable().scaledToFit().frame(width: 24, height: 24)
                RT("Muse Rewind \(String(year))", 15, lines: 1)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.bold)).glassCircle(size: 36)
                }
                .buttonStyle(.pressable)
            }
            .foregroundColor(.white)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func playTop() {
        guard let s = stats else { return }
        let ids = s.topTracks.compactMap(\.id).filter { store.library.byId[$0] != nil }
        guard !ids.isEmpty else { return }
        player.play(ids: ids, start: 0, context: "Muse Rewind \(year)")
    }
}

/// One story.
private struct RewindPageView: View {
    let page: RewindPage
    let stats: RewindStats
    let year: Int
    let playTop: () -> Void
    @State private var shown = false

    private var ac: Color { page.accent }

    var body: some View {
        content
            .foregroundColor(.white)
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { shown = true }
            }
    }

    private func rise(_ delay: Double, dx: CGFloat = 0, dy: CGFloat = 26) -> Rise { Rise(shown: shown, delay: delay, dx: dx, dy: dy) }

    @ViewBuilder private var content: some View {
        switch page {
        case .intro: intro
        case .minutes: minutes
        case .first: first
        case .genres: genres
        case .topArtist: topArtist
        case .artists: ranked(title: "Οι καλλιτέχνες σου", items: stats.topArtists.prefix(5).map { ($0.label, "\(RW.num(Int($0.minutes ?? 0))) λεπτά", $0.coverUrl, true, String?.none) })
        case .topSong: topSong
        case .songs: songs
        case .albums: ranked(title: "Τα albums της χρονιάς", items: stats.topAlbums.prefix(5).map { ($0.label, $0.artist ?? "", $0.coverUrl, false, String?.none) })
        case .habits: habits
        case .days: days
        case .persona: persona
        case .summary: RewindSummary(stats: stats, year: year)
        }
    }

    // ---- intro ----
    private var intro: some View {
        VStack(spacing: 18) {
            Spacer()
            RT("Muse", 30).modifier(rise(0, dy: -26))
            RT("REWIND", 66, lines: 1).modifier(rise(0.12))
            ZStack {
                Glow(color: ac, size: 260)
                RT(String(year), 104, color: ac, lines: 1).modifier(Floaty(amp: 6, period: 3.8, tilt: 0)).modifier(rise(0.26, dy: 60))
            }
            RT("Η χρονιά σου στη μουσική. Πάμε να τη θυμηθούμε.", 20, .semi).multilineTextAlignment(.center).modifier(rise(0.35))
            Spacer()
            RT("Πάτα δεξιά για το επόμενο, κράτα για παύση", 13, .medium).opacity(0.75).multilineTextAlignment(.center).modifier(rise(0.6))
        }
    }

    // ---- minutes ----
    private var minutes: some View {
        let mins = stats.totals.minutes
        let days = mins / 1440
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            RT("Φέτος άκουσες", 24).modifier(rise(0))
            CountUp(value: shown ? mins : 0)
                .font(rwFont(84))
                .kerning(-0.035 * 84)
                .foregroundColor(ac)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .animation(.easeOut(duration: 2), value: shown)
                .modifier(rise(0.08, dy: 40))
            RT("λεπτά μουσικής", 34).modifier(rise(0.2))
            RT(days >= 1 ? "Δηλαδή \(String(format: "%.1f", days)) ολόκληρες μέρες non-stop" : "Κάθε λεπτό μετράει", 19, .semi).opacity(0.9).modifier(rise(0.5))
            HStack(spacing: 10) {
                stat(RW.num(stats.totals.streams), "ακροάσεις")
                stat(RW.num(stats.totals.uniqueTracks), "τραγούδια")
                stat(RW.num(stats.totals.daysListened), "μέρες")
            }
            .modifier(rise(0.8))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RT(v, 22, lines: 1)
            RT(l, 12, .semi, lines: 1).opacity(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
    }

    private func hero<V: View>(_ size: CGFloat, @ViewBuilder _ v: () -> V) -> some View {
        ZStack {
            Glow(color: ac, size: size)
            v()
        }
    }

    // ---- first song ----
    private var first: some View {
        let f = stats.firstStream
        return VStack(spacing: 18) {
            Spacer()
            RT("Όλα ξεκίνησαν στις \(RW.day(f?.date)) με…", 24).multilineTextAlignment(.center).modifier(rise(0))
            hero(330) {
                Cover(path: f?.coverUrl, seed: f?.title ?? "first", size: 230, corner: 18, loadSize: 600)
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
                    .rotationEffect(.degrees(shown ? 0 : -8))
                    .modifier(Floaty())
                    .modifier(rise(0.15, dy: 60))
            }
            VStack(spacing: 4) {
                RT(f?.title ?? "", 30, lines: 2).multilineTextAlignment(.center)
                RT(f?.artist ?? "", 19, .medium, lines: 1).opacity(0.85)
            }
            .modifier(rise(0.35))
            RT("Το πρώτο τραγούδι της χρονιάς σου", 15, .semi, color: ac).modifier(rise(0.5))
            Spacer()
        }
    }

    // ---- genres ----
    private var genres: some View {
        let g = Array(stats.topGenres.prefix(5))
        let maxShare = g.map { $0.share ?? 0 }.max() ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            Spacer()
            RT("Το είδος σου ήταν", 24).modifier(rise(0))
            RT(g.first?.label ?? "", 52, color: ac, lines: 2).modifier(rise(0.1))
            VStack(spacing: 12) {
                ForEach(Array(g.enumerated()), id: \.offset) { i, x in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            RT(x.label, 17, .semi, lines: 1)
                            Spacer()
                            RT("\(String(format: "%.0f", x.share ?? 0))%", 17, .semi, lines: 1)
                        }
                        GeometryReader { geo in
                            Capsule().fill(Color.white.opacity(0.2))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(i == 0 ? ac : Color.white)
                                        .frame(width: shown ? geo.size.width * CGFloat((x.share ?? 0) / max(maxShare, 1)) : 0)
                                        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9).delay(0.3 + Double(i) * 0.11), value: shown)
                                }
                        }
                        .frame(height: 10)
                    }
                    .modifier(rise(0.25 + Double(i) * 0.085, dx: 50, dy: 0))
                }
            }
            Spacer()
        }
    }

    // ---- top artist ----
    private var topArtist: some View {
        let a = stats.topArtists[0]
        let share = stats.totals.minutes > 0 ? (a.minutes ?? 0) / stats.totals.minutes * 100 : 0
        return VStack(spacing: 16) {
            Spacer()
            RT("Ο καλλιτέχνης σου #1", 24).modifier(rise(0))
            hero(340) {
                Cover(path: a.coverUrl, seed: a.label, size: 240, circle: true, loadSize: 600)
                    .overlay(Circle().stroke(ac.opacity(0.9), lineWidth: 4))
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                    .scaleEffect(shown ? 1 : 0.6)
                    .animation(.spring(response: 0.8, dampingFraction: 0.6), value: shown)
                    .modifier(Floaty(amp: 6, period: 4, tilt: 0))
                    .modifier(rise(0.1))
            }
            RT(a.label, 42, lines: 2).multilineTextAlignment(.center).modifier(rise(0.25))
            RT("\(RW.num(Int(a.minutes ?? 0))) λεπτά · \(RW.num(a.streams ?? 0)) ακροάσεις", 19, .semi, color: ac).multilineTextAlignment(.center).modifier(rise(0.4))
            if share >= 1 {
                RT("Το \(String(format: "%.0f", share))% της χρονιάς σου ήταν δικό του", 15, .semi).opacity(0.85).multilineTextAlignment(.center).modifier(rise(0.55))
            }
            Spacer()
        }
    }

    // ---- top song ----
    private var topSong: some View {
        let t = stats.topTracks[0]
        return VStack(spacing: 16) {
            Spacer()
            RT("Το τραγούδι σου της χρονιάς", 24).multilineTextAlignment(.center).modifier(rise(0))
            hero(350) {
                Cover(path: t.coverUrl, seed: t.title ?? "top", size: 250, corner: 20, loadSize: 600)
                    .shadow(color: .black.opacity(0.45), radius: 34, y: 18)
                    .rotation3DEffect(.degrees(shown ? 0 : 50), axis: (x: 0, y: 1, z: 0))
                    .animation(easeA.delay(0.1), value: shown)
                    .modifier(Floaty())
                    .modifier(rise(0.1))
            }
            VStack(spacing: 4) {
                RT(t.title ?? "", 32, lines: 2).multilineTextAlignment(.center)
                RT(t.artist ?? "", 19, .medium, lines: 1).opacity(0.85)
            }
            .modifier(rise(0.3))
            RT("Το άκουσες \(RW.num(t.streams ?? 0)) φορές", 19, .bold, color: ac).modifier(rise(0.45))
            Spacer()
        }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            RT("Τα top τραγούδια σου", 32, lines: 2).modifier(rise(0))
            ForEach(Array(stats.topTracks.prefix(5).enumerated()), id: \.offset) { i, t in
                rankRow(i, title: t.title ?? "", sub: t.artist ?? "", cover: t.coverUrl, circle: false, trailing: "\(t.streams ?? 0)×")
                    .modifier(rise(0.12 + Double(i) * 0.085, dx: 70, dy: 0))
            }
            Button(action: playTop) {
                Label("Παίξε τα τραγούδια σου του \(String(year))", systemImage: "play.fill")
                    .font(rwFont(16, .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.pressable)
            .padding(.top, 8)
            .modifier(rise(0.7))
            Spacer()
        }
    }

    private func rankRow(_ i: Int, title: String, sub: String, cover: String?, circle: Bool, trailing: String?) -> some View {
        HStack(spacing: 12) {
            RT("\(i + 1)", 22, color: i == 0 ? ac : .white, lines: 1).frame(width: 28)
            Cover(path: cover, seed: title.isEmpty ? "\(i)" : title, size: 56, corner: 8, circle: circle)
            VStack(alignment: .leading, spacing: 2) {
                RT(title, 16, .bold, lines: 1)
                RT(sub, 14, .medium, lines: 1).opacity(0.8)
            }
            Spacer()
            if let trailing { RT(trailing, 14, .semi, lines: 1).opacity(0.85) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(i == 0 ? 0.38 : 0.24)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(i == 0 ? ac.opacity(0.7) : .clear, lineWidth: 1.5))
    }

    private func ranked(title: String, items: [(String, String, String?, Bool, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            RT(title, 32, lines: 2).modifier(rise(0))
            ForEach(Array(items.enumerated()), id: \.offset) { i, x in
                rankRow(i, title: x.0, sub: x.1, cover: x.2, circle: x.3, trailing: x.4)
                    .modifier(rise(0.12 + Double(i) * 0.085, dx: 70, dy: 0))
            }
            Spacer()
        }
    }

    // ---- habits ----
    private var habits: some View {
        let h = stats.peakHour ?? 20
        let hours = stats.minutesByHour.count == 24 ? stats.minutesByHour : Array(repeating: 0, count: 24)
        let maxH = max(hours.max() ?? 1, 1)
        let wd = stats.minutesByWeekday
        let bestDay = wd.indices.max(by: { wd[$0] < wd[$1] }).flatMap { wd[$0] > 0 ? RW.weekdays[$0] : nil }
        let mood: String = {
            switch h {
            case 0...4, 22...23: return "Νυχτοπούλι. Η μουσική σου ζωντανεύει όταν οι άλλοι κοιμούνται."
            case 5...10: return "Πρωινός τύπος. Ξεκινάς τη μέρα με μουσική."
            case 11...16: return "Μεσημεριανό groove. Η μουσική σε κρατάει όλη τη μέρα."
            default: return "Απογευματινό vibe. Η ώρα σου είναι μετά τη δουλειά."
            }
        }()
        return VStack(alignment: .leading, spacing: 14) {
            Spacer()
            RT("Η ώρα σου ήταν", 24).modifier(rise(0))
            RT(RW.hour(h), 80, color: ac, lines: 1).modifier(rise(0.1, dy: 40))
            RT(mood, 19, .semi).modifier(rise(0.25))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(i == h ? ac : Color.white.opacity(0.4))
                        .frame(height: shown ? max(3, 110 * CGFloat(hours[i] / maxH)) : 3)
                        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9).delay(0.3 + Double(i) * 0.025), value: shown)
                }
            }
            .frame(height: 110, alignment: .bottom)
            HStack {
                Text("00:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("23:00")
            }
            .font(rwFont(11, .semi)).opacity(0.7)
            if let d = bestDay {
                RT("Και η μέρα σου; Η \(d).", 19, .bold).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- days / streak / months ----
    private var days: some View {
        let m = stats.minutesByMonth
        let bestMonth = m.indices.max(by: { m[$0] < m[$1] }).flatMap { m[$0] > 0 ? RW.months[$0] : nil }
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            if let d = stats.topDay {
                RT("Η πιο μουσική σου μέρα", 24).modifier(rise(0))
                RT(RW.day(d.date), 54, color: ac, lines: 2).modifier(rise(0.1, dy: 40))
                RT("\(RW.num(Int(d.minutes))) λεπτά · \(RW.num(d.streams)) τραγούδια σε μία μέρα", 19, .semi).modifier(rise(0.2))
            }
            if stats.streak.longest > 1 {
                HStack(spacing: 14) {
                    RT("\(stats.streak.longest)", 46, color: ac, lines: 1)
                    VStack(alignment: .leading, spacing: 2) {
                        RT("μέρες στη σειρά", 22)
                        RT("από \(RW.day(stats.streak.longestFrom)) έως \(RW.day(stats.streak.longestTo))", 14, .medium).opacity(0.85)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.32)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ac.opacity(0.6), lineWidth: 1.5))
                .modifier(rise(0.4))
            }
            if let bm = bestMonth {
                RT("Ο μήνας σου: \(bm)", 19, .bold).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- persona ----
    private var persona: some View {
        let (sticker, name, line) = RewindPersona.pick(stats)
        return VStack(spacing: 18) {
            Spacer()
            RT("Ο μουσικός σου χαρακτήρας", 24).multilineTextAlignment(.center).modifier(rise(0))
            ZStack {
                Glow(color: ac, size: 320)
                Sparkles(accent: ac, seed: 99, count: 14, scale: 0.9).frame(width: 300, height: 300)
                if let ui = RWArt.image(sticker) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 230, height: 230)
                        .modifier(Floaty(amp: 10, period: 3.2, tilt: 3))
                        .scaleEffect(shown ? 1 : 0.01)
                        .rotationEffect(.degrees(shown ? 0 : -45))
                        .opacity(shown ? 1 : 0)
                        .animation(.spring(response: 0.8, dampingFraction: 0.55).delay(0.15), value: shown)
                }
            }
            RT(name, 42, color: ac, lines: 2).multilineTextAlignment(.center).modifier(rise(0.25))
            RT(line, 19, .semi, lines: 4).multilineTextAlignment(.center).opacity(0.9).modifier(rise(0.4))
            Spacer()
        }
    }
}

enum RewindPersona {
    /// (sticker artwork, title, line)
    static func pick(_ s: RewindStats) -> (String, String, String) {
        let total = max(s.totals.minutes, 1)
        let top = s.topArtists.first
        let topShare = (top?.minutes ?? 0) / total
        let h = s.peakHour ?? 18
        if topShare >= 0.25, let a = top?.label {
            return ("rw_persona_fan", "Ο Πιστός Fan", "Το \(Int(topShare * 100))% της χρονιάς σου ήταν \(a). Αυτό λέγεται αγάπη.")
        }
        if s.totals.uniqueArtists >= 120 {
            return ("rw_persona_explorer", "Ο Εξερευνητής", "\(RW.num(s.totals.uniqueArtists)) διαφορετικοί καλλιτέχνες. Δεν σε σταματάει τίποτα.")
        }
        if h >= 22 || h <= 4 {
            return ("rw_persona_night_owl", "Το Νυχτοπούλι", "Οι καλύτερες στιγμές σου με τη μουσική ήταν μετά τα μεσάνυχτα.")
        }
        if s.totals.skips > s.totals.streams / 2 {
            return ("rw_persona_impatient", "Ο Ανυπόμονος", "\(RW.num(s.totals.skips)) skips. Ξέρεις ακριβώς τι θέλεις να ακούσεις.")
        }
        if s.streak.longest >= 30 {
            return ("rw_persona_unstoppable", "Ο Ασταμάτητος", "\(s.streak.longest) μέρες στη σειρά με μουσική. Ούτε μία μέρα κενό.")
        }
        if let t = s.topTracks.first, (t.streams ?? 0) >= 60 {
            return ("rw_persona_repeat", "Ο Repeat Master", "Το \(t.title ?? "αγαπημένο σου") \(RW.num(t.streams ?? 0)) φορές. Και θα το ξανάκουγες.")
        }
        return ("rw_persona_music_lover", "Ο Μουσικόφιλος", "Λίγο απ' όλα, πάντα με το σωστό τραγούδι για τη στιγμή.")
    }
}

/* ---------------- summary card (shareable) ---------------- */

private struct RewindCard: View {
    let stats: RewindStats
    let year: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image("Logo").resizable().scaledToFit().frame(width: 30, height: 30)
                RT("MUSE REWIND \(String(year))", 18, color: Color(hex: "#E9B8FF"), lines: 1)
                Spacer()
            }
            HStack(alignment: .top, spacing: 14) {
                Cover(path: stats.topArtists.first?.coverUrl, seed: stats.topArtists.first?.label ?? "a", size: 120, corner: 14)
                VStack(alignment: .leading, spacing: 6) {
                    RT("Λεπτά", 12, .semi).opacity(0.75)
                    RT(RW.num(Int(stats.totals.minutes)), 30, lines: 1)
                    RT("Είδος", 12, .semi).opacity(0.75)
                    RT(stats.topGenres.first?.label ?? "—", 19, lines: 1)
                }
            }
            HStack(alignment: .top, spacing: 16) {
                column("Top καλλιτέχνες", stats.topArtists.prefix(5).map(\.label))
                column("Top τραγούδια", stats.topTracks.prefix(5).map { $0.title ?? "" })
            }
            RT("usemuse.space", 12, .semi).opacity(0.6)
        }
        .foregroundColor(.white)
        .padding(22)
        .background(
            ZStack {
                Color(hex: "#0B0814")
                if let ui = RWArt.image("rw_share") {
                    Image(uiImage: ui).resizable().scaledToFill()
                }
                LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    private func column(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RT(title, 12, .semi, lines: 1).opacity(0.75)
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                RT("\(i + 1). \(s)", 14, .semi, lines: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RewindSummary: View {
    let stats: RewindStats
    let year: Int
    @State private var image: UIImage?
    @State private var shown = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            RT("Αυτή ήταν η χρονιά σου", 24).modifier(Rise(shown: shown, delay: 0))
            RewindCard(stats: stats, year: year)
                .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                .scaleEffect(shown ? 1 : 0.85)
                .opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.8, dampingFraction: 0.7).delay(0.1), value: shown)
            if let image {
                ShareLink(item: Image(uiImage: image), preview: SharePreview("Muse Rewind \(String(year))", image: Image(uiImage: image))) {
                    Label("Κοινοποίηση", systemImage: "square.and.arrow.up")
                        .font(rwFont(16, .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.pressable)
            }
            Spacer()
        }
        .onAppear {
            shown = true
            Task { @MainActor in
                // give the covers a moment to arrive, then render the card for sharing
                try? await Task.sleep(nanoseconds: 900_000_000)
                let r = ImageRenderer(content: RewindCard(stats: stats, year: year).frame(width: 360))
                r.scale = 3
                image = r.uiImage
            }
        }
    }
}

/* ---------------- entry on Home ---------------- */

struct RewindBanner: View {
    let year: Int
    let open: () -> Void
    @State private var shine = false

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .leading) {
                Color(hex: "#0B0814")
                if let ui = RWArt.image("rw_banner") {
                    // The art is ~11:1; scaledToFill with only a height made it ~1090 pt wide and
                    // stretched the whole Home page past the screen. An overlay never sizes its parent.
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 96)
                        .overlay(Image(uiImage: ui).resizable().scaledToFill())
                        .clipped()
                }
                LinearGradient(colors: [.black.opacity(0.65), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                Sparkles(accent: Color(hex: "#FF5EC4"), seed: 7, count: 12, scale: 0.7)
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 120)
                        .rotationEffect(.degrees(20))
                        .offset(x: shine ? g.size.width + 120 : -240)
                }
                .allowsHitTesting(false)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        RT("MUSE REWIND \(String(year))", 22, lines: 1)
                        RT("Η χρονιά σου στη μουσική είναι εδώ", 14, .semi, lines: 1).opacity(0.9)
                    }
                    Spacer()
                    Image(systemName: "play.circle.fill").font(.system(size: 40))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 18)
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Color(hex: "#784BA0").opacity(0.45), radius: 14, y: 6)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .onAppear { withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) { shine = true } }
    }
}
