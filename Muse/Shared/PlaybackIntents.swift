import AppIntents
import Foundation

// Buttons in the widgets (iOS 17+). AudioPlaybackIntent runs inside the app's process, so the
// app's player handles them; the widget only needs the types (WIDGET_EXT is set there).

@available(iOS 17.0, *)
struct MuseTogglePlayIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play / Pause"
    init() {}
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXT
        await MainActor.run { WidgetBridge.player?.toggle() }
        #endif
        return .result()
    }
}

@available(iOS 17.0, *)
struct MuseNextIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Next"
    init() {}
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXT
        await MainActor.run { WidgetBridge.player?.next() }
        #endif
        return .result()
    }
}

@available(iOS 17.0, *)
struct MusePreviousIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Previous"
    init() {}
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXT
        await MainActor.run { WidgetBridge.player?.previous() }
        #endif
        return .result()
    }
}
