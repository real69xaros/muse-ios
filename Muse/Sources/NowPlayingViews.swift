import AVKit
import SwiftUI

/* ---------------- mini player (above the tab bar) ---------------- */

struct MiniPlayer: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var color = Theme.card2

    var body: some View {
        if let t = player.current {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Cover(path: t.coverUrl, seed: t.albumKey, size: 42, corner: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                        Text(t.artist).font(.caption).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    AirPlayButton().frame(width: 30, height: 30)
                    Button { store.toggleLike(t.id) } label: {
                        Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart").font(.title3)
                            .foregroundColor(store.isLiked(t.id) ? Theme.accent2 : .white)
                    }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).foregroundColor(.white).frame(width: 34)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                MiniProgress(clock: player.clock, duration: player.duration)
                    .frame(height: 2)
                    .padding(.horizontal, 10)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.9)).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous)))
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .onTapGesture { player.showNowPlaying = true }
            .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                if v.translation.width < -50 { player.next() } else if v.translation.width > 50 { player.previous() } else if v.translation.height < -30 { player.showNowPlaying = true }
            })
            .modifier(CoverColor(path: t.coverUrl, color: $color))
        }
    }
}

/// The mini player's thin progress line (the only part of it that follows every tick).
private struct MiniProgress: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double

    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.white).frame(width: g.size.width * CGFloat(duration > 0 ? min(1, clock.position / duration) : 0))
                }
        }
    }
}

/// System AirPlay / Bluetooth output picker.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Theme.accent2)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/* ---------------- full-screen player ---------------- */

struct NowPlayingView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @State private var color = Theme.card2
    @State private var sheet: NPSheet?
    @State private var drag: CGFloat = 0

    enum NPSheet: String, Identifiable {
        case lyrics, queue, eq
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [color, color.opacity(0.55), Color.black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if let t = player.current {
                content(t)
            } else {
                Button(tr("Κλείσιμο")) { player.showNowPlaying = false }
            }
        }
        .offset(y: max(0, drag))
        .gesture(DragGesture().onChanged { v in drag = v.translation.height }.onEnded { v in
            if v.translation.height > 140 { player.showNowPlaying = false }
            withAnimation(.spring()) { drag = 0 }
        })
        .modifier(CoverColor(path: player.current?.coverUrl, color: $color))
        .sheet(item: $sheet) { s in
            switch s {
            case .lyrics: LyricsView()
            case .queue: QueueView()
            case .eq: EqualizerView()
            }
        }
    }

    @ViewBuilder
    private func content(_ t: Track) -> some View {
        let w = UIScreen.main.bounds.width - 48
        VStack(spacing: 0) {
            HStack {
                Button { player.showNowPlaying = false } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)) }
                Spacer()
                VStack(spacing: 2) {
                    Text(tr("ΠΑΙΖΕΙ ΑΠΟ")).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.7))
                    Text(player.contextName.isEmpty ? "Muse" : player.contextName).font(.footnote.weight(.bold)).lineLimit(1)
                }
                Spacer()
                Menu {
                    TrackActions(track: t)
                } label: { Image(systemName: "ellipsis").font(.title3.weight(.semibold)).frame(width: 30, height: 30) }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 24)
            .padding(.top, 8)

            Spacer(minLength: 16)

            Cover(path: t.coverUrl, seed: t.albumKey, size: w, corner: 10, loadSize: 900)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.88)
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                    if v.translation.width < -60 { player.next() } else if v.translation.width > 60 { player.previous() }
                })

            Spacer(minLength: 16)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(.title2.weight(.bold)).foregroundColor(.white).lineLimit(1)
                    Button {
                        player.showNowPlaying = false
                        router.go(.artist(t.artistKey))
                    } label: {
                        Text(t.artist).font(.body).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button { store.toggleLike(t.id) } label: {
                    Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart").font(.title)
                        .foregroundColor(store.isLiked(t.id) ? Theme.accent2 : .white)
                }
            }
            .padding(.horizontal, 24)

            PlayerScrubber(clock: player.clock, duration: player.duration, seek: { v in player.seek(v) })
            .padding(.horizontal, 24)
            .padding(.top, 18)

            HStack {
                Button { player.cycleShuffle() } label: {
                    Image(systemName: "shuffle").font(.title3.weight(.semibold))
                        .foregroundColor(player.shuffle == .off ? .white.opacity(0.75) : Theme.accent2)
                        .overlay(alignment: .topTrailing) {
                            if player.shuffle == .smart { Image(systemName: "sparkle").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.accent2).offset(x: 7, y: -6) }
                        }
                }
                Spacer()
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 30)) }
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(Color.white).frame(width: 72, height: 72)
                        if player.loading {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 30)).foregroundColor(.black)
                        }
                    }
                }
                Spacer()
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)) }
                Spacer()
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.title3.weight(.semibold))
                        .foregroundColor(player.repeatMode == .off ? .white.opacity(0.75) : Theme.accent2)
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 28)
            .padding(.top, 10)

            HStack {
                Button { sheet = .lyrics } label: { Image(systemName: "quote.bubble").font(.title3) }
                Spacer()
                EQButton { sheet = .eq }
                Spacer()
                AirPlayButton().frame(width: 40, height: 40)
                Spacer()
                Menu {
                    Button(tr("Στο τέλος του τραγουδιού")) { player.sleep(minutes: 0) }
                    ForEach([5, 15, 30, 45, 60], id: \.self) { m in
                        Button(tr("\(m) λεπτά")) { player.sleep(minutes: m) }
                    }
                    if player.sleepAt != nil || player.sleepEndOfTrack {
                        Button(tr("Απενεργοποίηση χρονοδιακόπτη"), role: .destructive) { player.sleep(minutes: nil) }
                    }
                } label: {
                    Image(systemName: player.sleepAt != nil || player.sleepEndOfTrack ? "moon.zzz.fill" : "moon.zzz").font(.title3)
                        .foregroundColor(player.sleepAt != nil || player.sleepEndOfTrack ? Theme.accent2 : .white)
                }
                Spacer()
                Button { sheet = .queue } label: { Image(systemName: "list.bullet").font(.title3) }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 34)
            .padding(.top, 22)
            .padding(.bottom, 16)
        }
    }
}

/// Opens the equalizer; coloured while it is on.
private struct EQButton: View {
    @ObservedObject private var eq = Equalizer.shared
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "slider.vertical.3").font(.title3)
                .foregroundColor(eq.enabled ? Theme.accent2 : .white)
        }
    }
}

/// The scrubber fed by the playback clock; dragging state lives here too, so neither the ticks
/// nor a drag re-render the rest of the now-playing screen.
private struct PlayerScrubber: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    let seek: (Double) -> Void
    @State private var scrubbing: Double?

    var body: some View {
        Scrubber(position: scrubbing ?? clock.position, duration: duration) { v in
            scrubbing = v
        } onEnd: { v in
            seek(v)
            scrubbing = nil
        }
    }
}

struct Scrubber: View {
    let position: Double
    let duration: Double
    let onChange: (Double) -> Void
    let onEnd: (Double) -> Void
    @State private var active = false

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let frac = duration > 0 ? min(1, max(0, position / duration)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25)).frame(height: active ? 8 : 4)
                    Capsule().fill(Color.white).frame(width: g.size.width * frac, height: active ? 8 : 4)
                    Circle().fill(Color.white).frame(width: active ? 18 : 12, height: active ? 18 : 12)
                        .offset(x: g.size.width * frac - (active ? 9 : 6))
                }
                .frame(height: 20)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    active = true
                    onChange(Double(min(1, max(0, v.location.x / g.size.width))) * duration)
                }.onEnded { v in
                    active = false
                    onEnd(Double(min(1, max(0, v.location.x / g.size.width))) * duration)
                })
                .animation(.easeOut(duration: 0.15), value: active)
            }
            .frame(height: 20)
            HStack {
                Text(fmtTime(position))
                Spacer()
                Text("-" + fmtTime(max(0, duration - position)))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.white.opacity(0.7))
        }
    }
}

/* ---------------- lyrics ---------------- */

struct LyricsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var lyrics: Lyrics?
    @State private var loaded = false
    @State private var color = Theme.card2

    var body: some View {
        ZStack {
            color.ignoresSafeArea()
            if let l = lyrics {
                LyricsLines(lyrics: l, clock: player.clock, seek: { player.seek($0) })
            } else if loaded {
                VStack(spacing: 10) {
                    Image(systemName: "music.mic").font(.largeTitle)
                    Text(tr("Δεν υπάρχουν στίχοι για αυτό το τραγούδι"))
                }
                .foregroundColor(.white.opacity(0.75))
            } else {
                ProgressView()
            }
        }
        .task(id: player.current?.id) {
            loaded = false
            lyrics = nil
            if let t = player.current, t.hasLyrics { lyrics = await store.lyrics(t.id) }
            loaded = true
        }
        .modifier(CoverColor(path: player.current?.coverUrl, color: $color))
        .presentationDragIndicator(.visible)
    }
}

/// The lyric lines; only this part follows the playback clock (for the highlighted line).
private struct LyricsLines: View {
    let lyrics: Lyrics
    @ObservedObject var clock: PlaybackClock
    let seek: (Double) -> Void

    var body: some View {
        let l = lyrics
        let cur: Int? = l.synced ? l.lines.lastIndex(where: { $0.time <= clock.position + 0.25 }) : nil
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(l.lines.enumerated()), id: \.offset) { i, line in
                        Text(line.text.trimmingCharacters(in: .whitespaces).isEmpty ? "♪" : line.text)
                            .font(.system(size: 26, weight: .heavy))
                            .foregroundColor(.white.opacity(lineOpacity(i, cur, synced: l.synced)))
                            .id(i)
                            .onTapGesture { if l.synced { seek(line.time) } }
                    }
                }
                .padding(24)
                .padding(.vertical, 120)
            }
            .onChange(of: cur) { c in
                if let c { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(c, anchor: .center) } }
            }
        }
    }

    private func lineOpacity(_ i: Int, _ cur: Int?, synced: Bool) -> Double {
        guard synced else { return 0.9 }
        guard let cur else { return 0.45 }
        return i == cur ? 1 : (i < cur ? 0.6 : 0.4)
    }
}

/* ---------------- queue ---------------- */

struct QueueView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let t = player.current {
                    Section(tr("Παίζει τώρα")) {
                        HStack(spacing: 12) {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 44, corner: 5)
                            VStack(alignment: .leading) {
                                Text(t.title).foregroundColor(Theme.accent2)
                                Text(t.artist).font(.subheadline).foregroundColor(Theme.muted)
                            }
                        }
                    }
                }
                Section(player.contextName.isEmpty ? tr("Επόμενα") : tr("Επόμενα από: \(player.contextName)")) {
                    let up = player.upNext
                    ForEach(Array(up.enumerated()), id: \.offset) { i, t in
                        HStack(spacing: 12) {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 44, corner: 5)
                            VStack(alignment: .leading) {
                                Text(t.title).foregroundColor(.white).lineLimit(1)
                                Text(t.artist).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { player.jump(to: (player.index ?? 0) + 1 + i) }
                    }
                    .onDelete { player.removeFromQueue(at: $0) }
                    .onMove { player.moveInQueue(from: $0, to: $1) }
                    if up.isEmpty {
                        Text(tr("Η ουρά είναι άδεια")).foregroundColor(Theme.muted)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("Ουρά"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Τέλος")) { dismiss() } } }
        }
    }
}
