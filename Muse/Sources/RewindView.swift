import SwiftUI

/* ---------------- Muse Rewind: the year in music, as stories ---------------- */

extension Store {
    /// Rewind counts listens from its launch day on: each year's Rewind starts here at the earliest.
    static let rewindSince = "2026-12-02"

    /// Muse Rewind is still in testing: only the owner's account sees it.
    var rewindEnabled: Bool {
        user?.email.trimmingCharacters(in: .whitespaces).lowercased() == "owner@usemuse.space"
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

    static let palettes: [[Color]] = [
        [Color(hex: "#FF3CAC"), Color(hex: "#784BA0"), Color(hex: "#2B86C5")],
        [Color(hex: "#F7971E"), Color(hex: "#FF4E50"), Color(hex: "#8E2DE2")],
        [Color(hex: "#00C9FF"), Color(hex: "#3F2B96"), Color(hex: "#0F0C29")],
        [Color(hex: "#C6FF00"), Color(hex: "#00B09B"), Color(hex: "#0B3D2E")],
        [Color(hex: "#FF0080"), Color(hex: "#FF8C00"), Color(hex: "#40000A")],
        [Color(hex: "#A18CD1"), Color(hex: "#FBC2EB"), Color(hex: "#3A1C71")],
        [Color(hex: "#43E97B"), Color(hex: "#38F9D7"), Color(hex: "#0A2342")],
        [Color(hex: "#FDC830"), Color(hex: "#F37335"), Color(hex: "#2C0A3A")],
    ]
}

/// A number that counts up when it appears.
private struct CountUp: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(RW.num(Int(value.rounded()))) }
}

/// Slowly drifting gradient behind every story.
private struct RewindBackground: View {
    let colors: [Color]
    @State private var drift = false

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: drift ? .topLeading : .top, endPoint: drift ? .bottomTrailing : .bottom)
            Circle()
                .fill(colors.first?.opacity(0.55) ?? .clear)
                .frame(width: 420)
                .blur(radius: 90)
                .offset(x: drift ? 120 : -140, y: drift ? -260 : -120)
            Circle()
                .fill((colors.dropFirst().first ?? .clear).opacity(0.5))
                .frame(width: 360)
                .blur(radius: 90)
                .offset(x: drift ? -130 : 150, y: drift ? 300 : 180)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

/* ---------------- pages ---------------- */

private enum RewindPage: Hashable {
    case intro, minutes, first, genres, topArtist, artists, topSong, songs, albums, habits, days, persona, summary
}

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
                RewindBackground(colors: RW.palettes[index % RW.palettes.count])
                    .id("bg\(index)")
                    .transition(.opacity)
                RewindPageView(page: page, stats: s, year: year, playTop: playTop)
                    .id(index)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .opacity))
                    .padding(.top, 70)
                    .padding(.bottom, 30)
                tapZones
                chrome
            } else {
                RewindBackground(colors: RW.palettes[0])
                VStack(spacing: 16) {
                    if failed || stats != nil {
                        Text(failed ? "Δεν φόρτωσε το Rewind" : "Άκου λίγη ακόμα μουσική και ξαναέλα")
                            .font(.title3.weight(.bold)).multilineTextAlignment(.center)
                        Button("Κλείσιμο") { dismiss() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                    } else {
                        ProgressView().tint(.white).scaleEffect(1.4)
                        Text("Ετοιμάζουμε τη χρονιά σου…").font(.headline)
                    }
                }
                .foregroundColor(.white)
                .padding(30)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: index)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await load() }
        .task(id: "\(index)-\(pages.count)") { await runTimer() }
    }

    private func load() async {
        do {
            let s: RewindStats = try await API.shared.get("/me/stats?period=year&year=\(year)&since=\(Store.rewindSince)")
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

    private var chrome: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(0..<pages.count, id: \.self) { i in
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.white)
                                    .frame(width: g.size.width * (i < index ? 1 : (i == index ? progress : 0)))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                Image("Logo").resizable().scaledToFit().frame(width: 24, height: 24)
                Text("Muse Rewind \(String(year))").font(.subheadline.weight(.heavy))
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

    var body: some View {
        content
            .foregroundColor(.white)
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(0.15)) { shown = true }
            }
    }

    private func rise(_ delay: Double) -> some ViewModifier { Rise(shown: shown, delay: delay) }

    @ViewBuilder private var content: some View {
        switch page {
        case .intro: intro
        case .minutes: minutes
        case .first: first
        case .genres: genres
        case .topArtist: topArtist
        case .artists: ranked(title: "Οι καλλιτέχνες σου", items: stats.topArtists.prefix(5).map { ($0.label, "\(RW.num(Int($0.minutes ?? 0))) λεπτά", $0.coverUrl, true) })
        case .topSong: topSong
        case .songs: songs
        case .albums: ranked(title: "Τα albums της χρονιάς", items: stats.topAlbums.prefix(5).map { ($0.label, $0.artist ?? "", $0.coverUrl, false) })
        case .habits: habits
        case .days: days
        case .persona: persona
        case .summary: RewindSummary(stats: stats, year: year)
        }
    }

    // ---- intro ----
    private var intro: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("Muse").font(.system(size: 30, weight: .heavy)).modifier(rise(0))
            Text("REWIND").font(.system(size: 64, weight: .black)).kerning(2).modifier(rise(0.1))
            Text(String(year)).font(.system(size: 92, weight: .black)).foregroundStyle(.white.opacity(0.9)).modifier(rise(0.2))
            Text("Η χρονιά σου στη μουσική. Πάμε να τη θυμηθούμε.").font(.title3.weight(.semibold)).multilineTextAlignment(.center).modifier(rise(0.35))
            Spacer()
            Label("Πάτα δεξιά για το επόμενο, κράτα για παύση", systemImage: "hand.tap").font(.footnote).opacity(0.75).modifier(rise(0.6))
        }
    }

    // ---- minutes ----
    private var minutes: some View {
        let mins = stats.totals.minutes
        let days = mins / 1440
        return VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text("Φέτος άκουσες").font(.title2.weight(.bold)).modifier(rise(0))
            CountUp(value: shown ? mins : 0)
                .font(.system(size: 78, weight: .black))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .animation(.easeOut(duration: 2), value: shown)
            Text("λεπτά μουσικής").font(.system(size: 34, weight: .heavy)).modifier(rise(0.2))
            Text(days >= 1 ? "Δηλαδή \(String(format: "%.1f", days)) ολόκληρες μέρες non-stop 🎧" : "Κάθε λεπτό μετράει 🎧")
                .font(.title3.weight(.semibold)).opacity(0.9).modifier(rise(0.5))
            HStack(spacing: 14) {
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
            Text(v).font(.title2.weight(.black))
            Text(l).font(.caption.weight(.semibold)).opacity(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .museGlass(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // ---- first song ----
    private var first: some View {
        let f = stats.firstStream
        return VStack(spacing: 20) {
            Spacer()
            Text("Όλα ξεκίνησαν στις \(RW.day(f?.date)) με…").font(.title2.weight(.bold)).multilineTextAlignment(.center).modifier(rise(0))
            Cover(path: f?.coverUrl, seed: f?.title ?? "first", size: 230, corner: 18, loadSize: 600)
                .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
                .rotationEffect(.degrees(shown ? 0 : -8))
                .modifier(rise(0.15))
            VStack(spacing: 4) {
                Text(f?.title ?? "").font(.title.weight(.heavy)).multilineTextAlignment(.center)
                Text(f?.artist ?? "").font(.title3).opacity(0.85)
            }
            .modifier(rise(0.35))
            Text("Το πρώτο τραγούδι της χρονιάς σου").font(.subheadline.weight(.semibold)).opacity(0.75).modifier(rise(0.5))
            Spacer()
        }
    }

    // ---- genres ----
    private var genres: some View {
        let g = Array(stats.topGenres.prefix(5))
        let maxShare = g.map { $0.share ?? 0 }.max() ?? 1
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Το είδος σου ήταν").font(.title2.weight(.bold)).modifier(rise(0))
            Text(g.first?.label ?? "").font(.system(size: 52, weight: .black)).minimumScaleFactor(0.5).lineLimit(2).modifier(rise(0.1))
            VStack(spacing: 12) {
                ForEach(Array(g.enumerated()), id: \.offset) { i, x in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(x.label).font(.headline)
                            Spacer()
                            Text("\(String(format: "%.0f", x.share ?? 0))%").font(.headline.monospacedDigit())
                        }
                        GeometryReader { geo in
                            Capsule().fill(Color.white.opacity(0.2))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.white)
                                        .frame(width: shown ? geo.size.width * CGFloat((x.share ?? 0) / max(maxShare, 1)) : 0)
                                        .animation(.spring(response: 0.9, dampingFraction: 0.8).delay(0.3 + Double(i) * 0.12), value: shown)
                                }
                        }
                        .frame(height: 10)
                    }
                    .modifier(rise(0.25 + Double(i) * 0.1))
                }
            }
            Spacer()
        }
    }

    // ---- top artist ----
    private var topArtist: some View {
        let a = stats.topArtists[0]
        let share = stats.totals.minutes > 0 ? (a.minutes ?? 0) / stats.totals.minutes * 100 : 0
        return VStack(spacing: 18) {
            Spacer()
            Text("Ο καλλιτέχνης σου #1").font(.title2.weight(.bold)).modifier(rise(0))
            Cover(path: a.coverUrl, seed: a.label, size: 240, circle: true, loadSize: 600)
                .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 4))
                .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                .scaleEffect(shown ? 1 : 0.6)
                .modifier(rise(0.1))
            Text(a.label).font(.system(size: 44, weight: .black)).multilineTextAlignment(.center).minimumScaleFactor(0.5).lineLimit(2).modifier(rise(0.25))
            Text("\(RW.num(Int(a.minutes ?? 0))) λεπτά · \(RW.num(a.streams ?? 0)) ακροάσεις").font(.title3.weight(.semibold)).modifier(rise(0.4))
            if share >= 1 {
                Text("Το \(String(format: "%.0f", share))% της χρονιάς σου ήταν δικό του").font(.subheadline.weight(.semibold)).opacity(0.85).modifier(rise(0.55))
            }
            Spacer()
        }
    }

    // ---- top song ----
    private var topSong: some View {
        let t = stats.topTracks[0]
        return VStack(spacing: 18) {
            Spacer()
            Text("Το τραγούδι σου της χρονιάς").font(.title2.weight(.bold)).modifier(rise(0))
            Cover(path: t.coverUrl, seed: t.title ?? "top", size: 250, corner: 20, loadSize: 600)
                .shadow(color: .black.opacity(0.45), radius: 34, y: 18)
                .rotation3DEffect(.degrees(shown ? 0 : 50), axis: (x: 0, y: 1, z: 0))
                .modifier(rise(0.1))
            VStack(spacing: 4) {
                Text(t.title ?? "").font(.system(size: 34, weight: .black)).multilineTextAlignment(.center).minimumScaleFactor(0.6).lineLimit(2)
                Text(t.artist ?? "").font(.title3).opacity(0.85)
            }
            .modifier(rise(0.3))
            Text("Το άκουσες \(RW.num(t.streams ?? 0)) φορές 🔁").font(.title3.weight(.bold)).modifier(rise(0.45))
            Spacer()
        }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text("Τα top τραγούδια σου").font(.system(size: 32, weight: .black)).modifier(rise(0))
            ForEach(Array(stats.topTracks.prefix(5).enumerated()), id: \.offset) { i, t in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.title2.weight(.black)).frame(width: 28)
                    Cover(path: t.coverUrl, seed: t.title ?? "\(i)", size: 54, corner: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title ?? "").font(.headline).lineLimit(1)
                        Text(t.artist ?? "").font(.subheadline).opacity(0.8).lineLimit(1)
                    }
                    Spacer()
                    Text("\(t.streams ?? 0)×").font(.subheadline.weight(.bold).monospacedDigit()).opacity(0.85)
                }
                .modifier(rise(0.1 + Double(i) * 0.1))
            }
            Button(action: playTop) {
                Label("Παίξε τα τραγούδια σου του \(String(year))", systemImage: "play.fill")
                    .font(.headline)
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

    private func ranked(title: String, items: [(String, String, String?, Bool)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text(title).font(.system(size: 32, weight: .black)).modifier(rise(0))
            ForEach(Array(items.enumerated()), id: \.offset) { i, x in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.title2.weight(.black)).frame(width: 28)
                    Cover(path: x.2, seed: x.0, size: 58, corner: 8, circle: x.3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(x.0).font(.headline).lineLimit(1)
                        Text(x.1).font(.subheadline).opacity(0.8).lineLimit(1)
                    }
                    Spacer()
                }
                .modifier(rise(0.1 + Double(i) * 0.1))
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
        let bestDay = wd.indices.max(by: { wd[$0] < wd[$1] }).map { RW.weekdays[$0] }
        let mood: String = {
            switch h {
            case 0...4, 22...23: return "Νυχτοπούλι 🌙 Η μουσική σου ζωντανεύει όταν οι άλλοι κοιμούνται."
            case 5...10: return "Πρωινός τύπος ☀️ Ξεκινάς τη μέρα με μουσική."
            case 11...16: return "Μεσημεριανό groove 🌤️ Η μουσική σε κρατάει όλη τη μέρα."
            default: return "Απογευματινό vibe 🌆 Η ώρα σου είναι μετά τη δουλειά."
            }
        }()
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Η ώρα σου ήταν").font(.title2.weight(.bold)).modifier(rise(0))
            Text(RW.hour(h)).font(.system(size: 76, weight: .black)).modifier(rise(0.1))
            Text(mood).font(.title3.weight(.semibold)).modifier(rise(0.25))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(i == h ? Color.white : Color.white.opacity(0.4))
                        .frame(height: shown ? max(3, 110 * CGFloat(hours[i] / maxH)) : 3)
                        .animation(.spring(response: 0.8, dampingFraction: 0.75).delay(0.3 + Double(i) * 0.02), value: shown)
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
            .font(.caption2.weight(.semibold)).opacity(0.7)
            if let d = bestDay {
                Text("Και η μέρα σου; Η \(d).").font(.title3.weight(.bold)).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- days / streak / months ----
    private var days: some View {
        let m = stats.minutesByMonth
        let bestMonth = m.indices.max(by: { m[$0] < m[$1] }).flatMap { m[$0] > 0 ? RW.months[$0] : nil }
        return VStack(alignment: .leading, spacing: 18) {
            Spacer()
            if let d = stats.topDay {
                Text("Η πιο μουσική σου μέρα").font(.title2.weight(.bold)).modifier(rise(0))
                Text(RW.day(d.date)).font(.system(size: 54, weight: .black)).modifier(rise(0.1))
                Text("\(RW.num(Int(d.minutes))) λεπτά · \(RW.num(d.streams)) τραγούδια σε μία μέρα").font(.title3.weight(.semibold)).modifier(rise(0.2))
            }
            if stats.streak.longest > 1 {
                HStack(spacing: 12) {
                    Text("🔥").font(.system(size: 44))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(stats.streak.longest) μέρες στη σειρά").font(.title2.weight(.black))
                        Text("από \(RW.day(stats.streak.longestFrom)) έως \(RW.day(stats.streak.longestTo))").font(.subheadline).opacity(0.85)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .museGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .modifier(rise(0.4))
            }
            if let bm = bestMonth {
                Text("Ο μήνας σου: \(bm) 📅").font(.title3.weight(.bold)).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- persona ----
    private var persona: some View {
        let (emoji, name, line) = RewindPersona.pick(stats)
        return VStack(spacing: 20) {
            Spacer()
            Text("Ο μουσικός σου χαρακτήρας").font(.title2.weight(.bold)).modifier(rise(0))
            Text(emoji).font(.system(size: 110)).scaleEffect(shown ? 1 : 0.2).rotationEffect(.degrees(shown ? 0 : -30)).modifier(rise(0.1))
            Text(name).font(.system(size: 44, weight: .black)).multilineTextAlignment(.center).modifier(rise(0.25))
            Text(line).font(.title3.weight(.semibold)).multilineTextAlignment(.center).opacity(0.9).modifier(rise(0.4))
            Spacer()
        }
    }
}

private struct Rise: ViewModifier {
    let shown: Bool
    let delay: Double
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 28)
            .animation(.spring(response: 0.7, dampingFraction: 0.82).delay(delay), value: shown)
    }
}

enum RewindPersona {
    static func pick(_ s: RewindStats) -> (String, String, String) {
        let total = max(s.totals.minutes, 1)
        let top = s.topArtists.first
        let topShare = (top?.minutes ?? 0) / total
        let h = s.peakHour ?? 18
        if topShare >= 0.25, let a = top?.label {
            return ("💜", "Ο Πιστός Fan", "Το \(Int(topShare * 100))% της χρονιάς σου ήταν \(a). Αυτό λέγεται αγάπη.")
        }
        if s.totals.uniqueArtists >= 120 {
            return ("🧭", "Ο Εξερευνητής", "\(RW.num(s.totals.uniqueArtists)) διαφορετικοί καλλιτέχνες. Δεν σε σταματάει τίποτα.")
        }
        if h >= 22 || h <= 4 {
            return ("🌙", "Το Νυχτοπούλι", "Οι καλύτερες στιγμές σου με τη μουσική ήταν μετά τα μεσάνυχτα.")
        }
        if s.totals.skips > s.totals.streams / 2 {
            return ("⏭️", "Ο Ανυπόμονος", "\(RW.num(s.totals.skips)) skips. Ξέρεις ακριβώς τι θέλεις να ακούσεις.")
        }
        if s.streak.longest >= 30 {
            return ("🔥", "Ο Ασταμάτητος", "\(s.streak.longest) μέρες στη σειρά με μουσική. Ούτε μία μέρα κενό.")
        }
        if let t = s.topTracks.first, (t.streams ?? 0) >= 60 {
            return ("🔁", "Ο Repeat Master", "Το \(t.title ?? "αγαπημένο σου") \(RW.num(t.streams ?? 0)) φορές. Και θα το ξανάκουγες.")
        }
        return ("🎧", "Ο Μουσικόφιλος", "Λίγο απ' όλα, πάντα με το σωστό τραγούδι για τη στιγμή.")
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
                Text("MUSE REWIND \(String(year))").font(.system(size: 18, weight: .black)).kerning(1)
                Spacer()
            }
            HStack(alignment: .top, spacing: 14) {
                Cover(path: stats.topArtists.first?.coverUrl, seed: stats.topArtists.first?.label ?? "a", size: 120, corner: 14)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Λεπτά").font(.caption.weight(.bold)).opacity(0.75)
                    Text(RW.num(Int(stats.totals.minutes))).font(.system(size: 30, weight: .black))
                    Text("Είδος").font(.caption.weight(.bold)).opacity(0.75)
                    Text(stats.topGenres.first?.label ?? "—").font(.title3.weight(.black)).lineLimit(1)
                }
            }
            HStack(alignment: .top, spacing: 16) {
                column("Top καλλιτέχνες", stats.topArtists.prefix(5).map(\.label))
                column("Top τραγούδια", stats.topTracks.prefix(5).map { $0.title ?? "" })
            }
            Text("usemuse.space").font(.caption.weight(.bold)).opacity(0.6)
        }
        .foregroundColor(.white)
        .padding(22)
        .background(
            LinearGradient(colors: [Color(hex: "#FF3CAC"), Color(hex: "#784BA0"), Color(hex: "#2B86C5")], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func column(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.bold)).opacity(0.75)
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                Text("\(i + 1). \(s)").font(.subheadline.weight(.bold)).lineLimit(1)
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
            Text("Αυτή ήταν η χρονιά σου").font(.title2.weight(.black))
            RewindCard(stats: stats, year: year)
                .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                .scaleEffect(shown ? 1 : 0.85)
                .opacity(shown ? 1 : 0)
            if let image {
                ShareLink(item: Image(uiImage: image), preview: SharePreview("Muse Rewind \(String(year))", image: Image(uiImage: image))) {
                    Label("Κοινοποίηση", systemImage: "square.and.arrow.up")
                        .font(.headline)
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
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { shown = true }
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
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MUSE REWIND \(String(year))").font(.system(size: 20, weight: .black)).kerning(0.5)
                    Text("Η χρονιά σου στη μουσική είναι εδώ").font(.subheadline.weight(.semibold)).opacity(0.9)
                }
                Spacer()
                Image(systemName: "play.circle.fill").font(.system(size: 40))
            }
            .foregroundColor(.white)
            .padding(18)
            .background(
                LinearGradient(colors: [Color(hex: "#FF3CAC"), Color(hex: "#784BA0"), Color(hex: "#2B86C5")], startPoint: shine ? .leading : .topLeading, endPoint: shine ? .trailing : .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color(hex: "#784BA0").opacity(0.5), radius: 14, y: 6)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .onAppear { withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { shine = true } }
    }
}
