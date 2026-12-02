import SwiftUI

/// Equalizer screen: on/off, presets and 10 band sliders (drag up/down).
struct EqualizerView: View {
    @ObservedObject private var eq = Equalizer.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Toggle(isOn: Binding(get: { eq.enabled }, set: { eq.setEnabled($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Equalizer").font(.headline)
                            Text(tr("Ισχύει για όλα τα τραγούδια, και τα κατεβασμένα.")).font(.footnote).foregroundColor(Theme.muted)
                        }
                    }
                    .tint(Theme.accent2)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Equalizer.presets) { p in
                                Button {
                                    eq.apply(p)
                                    if !eq.enabled { eq.setEnabled(true) }
                                } label: {
                                    Text(p.name)
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Capsule().fill(eq.preset == p.id ? Theme.accent2 : Color.white.opacity(0.1)))
                                        .foregroundColor(eq.preset == p.id ? .black : .white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(Equalizer.frequencies.enumerated()), id: \.offset) { i, f in
                            BandSlider(
                                value: eq.gains[i],
                                label: f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))",
                                active: eq.enabled,
                                set: { eq.setGain(i, $0) }
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))

                    HStack {
                        Text(tr("Προφίλ: \(eq.presetName)")).font(.footnote).foregroundColor(Theme.muted)
                        Spacer()
                        Button(tr("Επαναφορά")) { eq.reset() }.font(.footnote.weight(.semibold))
                    }
                    Text(tr("Όταν ανεβάζεις μπάντες, η συνολική ένταση χαμηλώνει λίγο για να μη \"σπάει\" ο ήχος.")).font(.footnote).foregroundColor(Theme.muted)
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Equalizer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Τέλος")) { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// One vertical band: -12…+12 dB.
private struct BandSlider: View {
    let value: Float
    let label: String
    let active: Bool
    let set: (Float) -> Void

    private let height: CGFloat = 200

    var body: some View {
        VStack(spacing: 8) {
            Text(value == 0 ? "0" : String(format: "%+.0f", value))
                .font(.caption2.monospacedDigit())
                .foregroundColor(Theme.muted)
            GeometryReader { g in
                let h = g.size.height
                let frac = CGFloat((value + Equalizer.maxGain) / (2 * Equalizer.maxGain))
                let y = h * (1 - frac)
                ZStack(alignment: .top) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 4)
                    Rectangle().fill(Color.white.opacity(0.25)).frame(width: 14, height: 1).offset(y: h / 2)
                    Capsule()
                        .fill(active ? Theme.accent2 : Color.white.opacity(0.4))
                        .frame(width: 4, height: abs(y - h / 2))
                        .offset(y: min(y, h / 2))
                    Circle()
                        .fill(Color.white)
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(y: y - 9)
                }
                .frame(width: g.size.width, height: h)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let f = 1 - max(0, min(1, v.location.y / h))
                    set(Float(f) * 2 * Equalizer.maxGain - Equalizer.maxGain)
                })
            }
            .frame(height: height)
            Text(label).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.8))
        }
    }
}
