import AppIntents
import SwiftUI
import WidgetKit

/* ---------------- data ---------------- */

struct NPEntry: TimelineEntry {
    let date: Date
    let np: MuseShared.NowPlaying?
    let cover: UIImage?
}

struct NPProvider: TimelineProvider {
    func placeholder(in context: Context) -> NPEntry {
        NPEntry(date: Date(), np: MuseShared.NowPlaying(title: "Muse", artist: "Muse", playing: false, trackId: "", a1: "#965CD6", a2: "#F07062", lang: nil), cover: nil)
    }
    func getSnapshot(in context: Context, completion: @escaping (NPEntry) -> Void) {
        completion(load())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NPEntry>) -> Void) {
        // the app reloads the widgets whenever the song or play / pause changes
        completion(Timeline(entries: [load()], policy: .never))
    }
    private func load() -> NPEntry {
        let img = MuseShared.coverURL.flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
        let np = MuseShared.read()
        // same language as the app
        L10n.lang = np?.lang ?? L10n.initial()
        return NPEntry(date: Date(), np: np, cover: img)
    }
}

/* ---------------- helpers ---------------- */

private func color(_ hex: String) -> Color {
    var s = hex
    if s.hasPrefix("#") { s.removeFirst() }
    let v = UInt64(s, radix: 16) ?? 0x965CD6
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

extension View {
    @ViewBuilder
    func widgetBackground<B: View>(_ b: B) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget) { b }
        } else {
            background(b)
        }
    }
}

/// Play / next / previous: real buttons on iOS 17+, plain icons (tap opens Muse) before.
struct ControlButton: View {
    enum Kind { case previous, toggle, next }
    let kind: Kind
    let playing: Bool
    var size: CGFloat = 18

    private var icon: String {
        switch kind {
        case .previous: return "backward.fill"
        case .next: return "forward.fill"
        case .toggle: return playing ? "pause.fill" : "play.fill"
        }
    }

    var body: some View {
        let img = Image(systemName: icon).font(.system(size: size, weight: .bold)).foregroundColor(.white).frame(width: size * 2, height: size * 2)
        if #available(iOSApplicationExtension 17.0, *) {
            switch kind {
            case .previous: Button(intent: MusePreviousIntent()) { img }.buttonStyle(.plain)
            case .toggle: Button(intent: MuseTogglePlayIntent()) { img }.buttonStyle(.plain)
            case .next: Button(intent: MuseNextIntent()) { img }.buttonStyle(.plain)
            }
        } else {
            img
        }
    }
}

struct CoverImage: View {
    let entry: NPEntry
    var body: some View {
        if let c = entry.cover {
            Image(uiImage: c).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [color(entry.np?.a1 ?? "#965CD6"), color(entry.np?.a2 ?? "#F07062")], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image("Logo").resizable().scaledToFit().padding(14)
            }
        }
    }
}

/* ---------------- views ---------------- */

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: NPEntry

    private var title: String { entry.np?.title ?? "Muse" }
    private var artist: String { entry.np?.artist ?? tr("Πάτα για να ανοίξεις το Muse") }
    private var playing: Bool { entry.np?.playing ?? false }
    private var bg: some View {
        LinearGradient(colors: [color(entry.np?.a1 ?? "#965CD6").opacity(0.55), Color(red: 0.07, green: 0.06, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        content.widgetURL(URL(string: "muse://nowplaying"))
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    CoverImage(entry: entry).frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Spacer()
                    if entry.np != nil {
                        ControlButton(kind: .toggle, playing: playing, size: 16)
                            .background(Circle().fill(Color.white.opacity(0.18)))
                    }
                }
                Spacer(minLength: 0)
                Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(2)
                Text(artist).font(.system(size: 12)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
            }
            .widgetBackground(bg)

        case .systemMedium:
            HStack(spacing: 14) {
                CoverImage(entry: entry).frame(width: 118, height: 118).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image("Logo").resizable().scaledToFit().frame(width: 16, height: 16)
                        Text(playing ? tr("Παίζει τώρα") : "Muse").font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                    }
                    Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(.white).lineLimit(2)
                    Text(artist).font(.system(size: 13)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                    Spacer(minLength: 0)
                    if entry.np != nil {
                        HStack(spacing: 10) {
                            ControlButton(kind: .previous, playing: playing, size: 15)
                            ControlButton(kind: .toggle, playing: playing, size: 18).background(Circle().fill(Color.white.opacity(0.2)))
                            ControlButton(kind: .next, playing: playing, size: 15)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .widgetBackground(bg)

        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if entry.np != nil {
                    ControlButton(kind: .toggle, playing: playing, size: 16)
                } else {
                    Image("Logo").resizable().scaledToFit().padding(10)
                }
            }
            .widgetBackground(Color.clear)

        case .accessoryRectangular:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Label(playing ? tr("Παίζει") : "Muse", systemImage: playing ? "waveform" : "music.note").font(.system(size: 12, weight: .semibold))
                    Text(title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Text(artist).font(.system(size: 12)).lineLimit(1).opacity(0.75)
                }
                Spacer(minLength: 0)
                if entry.np != nil {
                    ControlButton(kind: .toggle, playing: playing, size: 14)
                }
            }
            .widgetBackground(Color.clear)

        case .accessoryInline:
            Label(entry.np == nil ? "Muse" : "\(title) · \(artist)", systemImage: "music.note")
                .widgetBackground(Color.clear)

        default:
            Text(title).widgetBackground(bg)
        }
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MuseNowPlaying", provider: NPProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Muse")
        .description(tr("Τι παίζει τώρα, με play / pause και επόμενο."))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct MuseWidgets: WidgetBundle {
    init() { L10n.lang = L10n.initial() }
    var body: some Widget {
        NowPlayingWidget()
    }
}
