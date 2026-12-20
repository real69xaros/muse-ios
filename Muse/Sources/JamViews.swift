import SwiftUI

/// The Jam pill above the mini player: "Jam · N people" with the members' avatars. Tap = Jam sheet.
struct JamCapsule: View {
    @EnvironmentObject var social: SocialStore

    var body: some View {
        if let j = social.jam {
            Button { social.showJam = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.2.wave.2.fill").font(.subheadline.weight(.semibold))
                    Text(tr("Jam · \(j.capacityLabel)")).font(.subheadline.weight(.bold)).lineLimit(1)
                    HStack(spacing: -8) {
                        ForEach(j.members.prefix(4)) { m in
                            Avatar(m, size: 24).overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1.5))
                        }
                    }
                    if !j.canControl {
                        Image(systemName: "lock.fill").font(.caption2)
                    }
                    Image(systemName: "chevron.up").font(.caption.weight(.bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Theme.gradient))
                .shadow(color: Theme.accent.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.pressable)
            .transition(.scale.combined(with: .opacity))
        }
    }
}

/// Jam settings and members (sheet with detents): invite, everyone controls, make admin, remove, Exit jam.
/// Without a Jam: "Start a Jam".
struct JamSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    @State private var inviting = false
    @State private var starting = false

    var body: some View {
        NavigationStack {
            Group {
                if let j = social.jam {
                    jamList(j)
                } else {
                    startView
                }
            }
            .background(Theme.bg)
            .navigationTitle("Jam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Τέλος")) { dismiss() } }
            }
            .sheet(isPresented: $inviting) {
                UserPickerSheet(title: tr("Πρόσκληση στο Jam"), multiple: true, exclude: Set((social.jam?.members ?? []).map { $0.id })) { users in
                    Task {
                        if social.jam == nil {
                            await social.startJam(userIds: users.map { $0.id })
                        } else {
                            await social.inviteToJam(userIds: users.map { $0.id })
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var startView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "person.2.wave.2.fill").font(.system(size: 54)).foregroundStyle(Theme.gradient)
            Text(tr("Ακούστε μαζί")).font(.title2.weight(.bold)).foregroundColor(.white)
            Text(tr("Ξεκίνα ένα Jam: οι φίλοι σου ακούνε ό,τι παίζει σε συγχρονισμό και μπορούν να προσθέτουν τραγούδια στην ουρά."))
                .font(.subheadline).foregroundColor(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 30)
            Button {
                starting = true
                Haptics.tap()
                Task {
                    await social.startJam()
                    starting = false
                    if social.jam != nil { inviting = true }
                }
            } label: {
                HStack {
                    if starting { ProgressView().tint(.black) }
                    Text(tr("Ξεκίνα ένα Jam")).font(.headline)
                }
                .foregroundColor(.black)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.pressable)
            .disabled(starting)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func jamList(_ j: Jam) -> some View {
        let admin = social.amJamAdmin
        return List {
            if let t = j.trackId.flatMap({ store.library.byId[$0] }) {
                Section {
                    HStack(spacing: 12) {
                        Cover(path: t.coverUrl, seed: t.albumKey, size: 52, corner: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.headline).foregroundColor(.white).lineLimit(1)
                            Text(t.artist).font(.subheadline).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        if j.playing { LiveBars(height: 14) }
                    }
                    if !j.canControl {
                        Label(tr("Μόνο ο διαχειριστής του Jam ελέγχει την αναπαραγωγή"), systemImage: "lock")
                            .font(.footnote).foregroundColor(Theme.muted)
                    }
                } header: {
                    Text(j.chatName.map { tr("Jam της ομάδας \($0)") } ?? tr("Παίζει τώρα"))
                }
                .listRowBackground(Theme.card)
            }

            Section {
                ForEach(j.members) { m in
                    HStack {
                        UserRow(user: m, subtitle: m.id == j.adminId ? tr("Διαχειριστής") : nil)
                        if m.id == j.adminId {
                            Image(systemName: "crown.fill").foregroundColor(.yellow)
                        }
                    }
                    .contextMenu {
                        if admin && m.id != social.myId {
                            Button { social.makeJamAdmin(m.id) } label: { Label(tr("Κάνε διαχειριστή"), systemImage: "crown") }
                            Button(role: .destructive) { social.removeFromJam(m.id) } label: { Label(tr("Αφαίρεση από το Jam"), systemImage: "person.fill.xmark") }
                        }
                    }
                    .swipeActions {
                        if admin && m.id != social.myId {
                            Button(role: .destructive) { social.removeFromJam(m.id) } label: { Label(tr("Αφαίρεση"), systemImage: "person.fill.xmark") }
                            Button { social.makeJamAdmin(m.id) } label: { Label(tr("Διαχειριστής"), systemImage: "crown") }
                                .tint(.orange)
                        }
                    }
                }
                ForEach(j.invited) { u in
                    UserRow(user: u, subtitle: tr("Έχει προσκληθεί"))
                        .opacity(0.6)
                        .swipeActions {
                            if admin {
                                Button(role: .destructive) { social.removeFromJam(u.id) } label: { Label(tr("Ακύρωση"), systemImage: "xmark") }
                            }
                        }
                }
                Button {
                    social.copyJamLink()
                } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                Button { inviting = true } label: { Label(tr("Πρόσκληση φίλων"), systemImage: "person.badge.plus") }
            } header: {
                Text(tr("\(j.capacityLabel) άτομα"))
            }
            .listRowBackground(Theme.card)

            if admin {
                Section {
                    Toggle(isOn: Binding(get: { j.everyoneControls }, set: { social.setEveryoneControls($0) })) {
                        Label(tr("Όλοι ελέγχουν την αναπαραγωγή"), systemImage: "hand.raised")
                    }
                } footer: {
                    Text(tr("Κράτα πατημένο ένα μέλος για «Κάνε διαχειριστή» ή «Αφαίρεση»."))
                }
                .listRowBackground(Theme.card)
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(tr("Καθυστέρηση ήχου στο Jam"), systemImage: "speaker.wave.2")
                        Spacer()
                        Text("\(Int(social.jamOffsetMs.rounded())) ms").foregroundColor(Theme.muted).monospacedDigit()
                    }
                    Slider(value: $social.jamOffsetMs, in: -500...500, step: 10)
                    if !social.jamSyncInfo.isEmpty {
                        Text(social.jamSyncInfo).font(.caption2).foregroundColor(Theme.muted).monospacedDigit()
                    }
                }
            } footer: {
                Text(tr("Ανέβασέ το αν αυτή η συσκευή ακούγεται πίσω (Bluetooth)"))
            }
            .listRowBackground(Theme.card)

            let queue = j.queue.compactMap { store.library.byId[$0] }
            if !queue.isEmpty {
                Section(tr("Ουρά του Jam")) {
                    ForEach(Array(queue.prefix(30).enumerated()), id: \.offset) { _, t in
                        HStack(spacing: 10) {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 36, corner: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.subheadline).foregroundColor(.white).lineLimit(1)
                                Text(t.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }

        }
        .scrollContentBackground(.hidden)
        // Exit stays pinned at the bottom of the sheet: at the end of the list (after the members
        // and up to 30 queued songs) it was off screen, especially at the half-height detent.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                Button {
                    Haptics.tap()
                    social.leaveJam()
                    dismiss()
                } label: {
                    Label(tr("Έξοδος από το Jam"), systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.body.weight(.bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(Color.red.opacity(0.85)))
                }
                .buttonStyle(.pressable)
                Text(tr("Συνεχίζεις να ακούς μόνος σου από εκεί που είσαι."))
                    .font(.caption)
                    .foregroundColor(Theme.muted)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(Theme.bg)
        }
    }
}
