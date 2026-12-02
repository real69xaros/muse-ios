import Foundation

/// Smarter shuffle (same rules as the desktop and Android apps):
///  - weighted random order: liked songs a bit earlier, recently played songs later;
///  - the same artist / album never back to back;
///  - Smart Shuffle mixes in similar library songs (same artists / genres) and plays everything as a
///    flow: each song fits the one before (same genre first, then shared artists and era), so trap
///    follows trap and a recommended song lands next to the songs it sounds like.
enum SmartShuffle {
    struct Taste {
        var liked: Set<String>
        var recent: [String]
        /// Songs Smart Shuffle added lately (picked less often).
        var seenRecs: Set<String> = []
    }

    private static let recentWindow = 40

    private static func weight(_ id: String, _ t: Taste) -> Double {
        var w = 1.0
        if t.liked.contains(id) { w += 0.6 }
        if let p = t.recent.prefix(recentWindow).firstIndex(of: id) {
            w *= 0.12 + 0.88 * (Double(p) / Double(recentWindow))
        }
        return w
    }

    private static func draw(_ w: Double) -> Double { pow(max(Double.random(in: 0..<1), 1e-12), 1.0 / w) }

    static func artistOf(_ t: Track) -> String { t.artist.isEmpty ? "?" + t.id : t.artist.trimmingCharacters(in: .whitespaces).lowercased() }
    private static func albumOf(_ t: Track) -> String { t.album.isEmpty ? "?" + t.id : artistOf(t) + "|" + t.album.trimmingCharacters(in: .whitespaces).lowercased() }

    static func order(_ tracks: [Track], _ taste: Taste, before: Track? = nil) -> [Track] {
        let keyed = tracks.map { (draw(weight($0.id, taste)), $0) }.sorted { $0.0 > $1.0 }.map { $0.1 }
        return spread(keyed, before: before)
    }

    static func spread(_ input: [Track], before: Track?) -> [Track] {
        var pool = input
        var hist: [Track] = before.map { [$0] } ?? []
        var out: [Track] = []
        out.reserveCapacity(pool.count)
        while !pool.isEmpty {
            let look = min(pool.count, 12)
            let strict = (0..<look).first { k in
                let c = pool[k]
                let lastTwo = hist.suffix(2)
                let artistOk = !lastTwo.contains { artistOf($0) == artistOf(c) }
                let albumOk = hist.last.map { albumOf($0) != albumOf(c) } ?? true
                return artistOk && albumOk
            }
            let loose = strict ?? (0..<look).first { k in
                hist.last.map { artistOf($0) != artistOf(pool[k]) && albumOf($0) != albumOf(pool[k]) } ?? true
            }
            let t = pool.remove(at: loose ?? 0)
            hist.append(t)
            out.append(t)
        }
        return repair(out, before: before)
    }

    /// Fixes a same-artist pair the greedy pass was cornered into, by moving it to an earlier gap.
    private static func repair(_ list: [Track], before: Track?) -> [Track] {
        var out = list
        for _ in 0..<out.count {
            guard out.count > 1, let bad = stride(from: out.count - 1, through: 1, by: -1).first(where: { artistOf(out[$0]) == artistOf(out[$0 - 1]) }) else { return out }
            var rest = out
            let t = rest.remove(at: bad)
            let a = artistOf(t)
            guard let j = (0...rest.count).first(where: { g in
                let left = g == 0 ? before.map(artistOf) : artistOf(rest[g - 1])
                let right = g < rest.count ? artistOf(rest[g]) : nil
                return left != a && right != a
            }) else { return out }
            rest.insert(t, at: j)
            out = rest
        }
        return out
    }

    private static func genreWords(_ t: Track) -> [String] {
        let parts = t.genre.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Array(Set(parts.filter { $0.count >= 3 }))
    }
    private static func genresOf(_ t: Track) -> [String] {
        t.genre.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    static func recommend(base: [Track], lib: Library, taste: Taste, n: Int) -> [Track] {
        guard !base.isEmpty, n > 0 else { return [] }
        let inSet = Set(base.map { $0.id })
        var artists: [String: Double] = [:]
        var genres: [String: Double] = [:]
        var words: [String: Double] = [:]
        for t in base {
            artists[artistOf(t), default: 0] += 1
            for g in genresOf(t) { genres[g, default: 0] += 1 }
            for w in genreWords(t) { words[w, default: 0] += 1 }
        }
        let count = Double(base.count)
        // every artist name of the list (features too), and the artists they make songs with
        var names: [String: Double] = [:]
        for t in base {
            for n in Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !n.isEmpty { names[n, default: 0] += 1 }
        }
        var related: [String: Double] = [:]
        for t in lib.tracks {
            let ns = Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
            guard ns.count >= 2 else { continue }
            let share = ns.map { names[$0] ?? 0 }.max() ?? 0
            if share > 0 { for n in ns where names[n] == nil { related[n] = max(related[n] ?? 0, share) } }
        }
        var scored: [(Double, Track)] = []
        for t in lib.tracks where !inSet.contains(t.id) {
            let ns = t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let a = max(artists[artistOf(t)] ?? 0, ns.map { names[$0] ?? 0 }.max() ?? 0) / count
            let rel = (ns.map { related[$0] ?? 0 }.max() ?? 0) / count
            let g = genresOf(t).map { (genres[$0] ?? 0) / count }.max() ?? 0
            // "Electro House" ~ "House": half a genre match
            let gw = (genreWords(t).map { (words[$0] ?? 0) / count }.max() ?? 0) * 0.5
            // a little of every kind of match, so it isn't always the same artist again
            let s = 3 * a.squareRoot() + 2 * rel.squareRoot() + 2.5 * max(g, gw).squareRoot()
            if s > 0 {
                let w = s * weight(t.id, taste) * (taste.seenRecs.contains(t.id) ? 0.15 : 1.0)
                scored.append((draw(w), t))
            }
        }
        scored.sort { $0.0 > $1.0 }
        var per: [String: Int] = [:]
        var out: [Track] = []
        for (_, t) in scored {
            let k = artistOf(t)
            if per[k, default: 0] >= 3 { continue }
            per[k, default: 0] += 1
            out.append(t)
            if out.count >= n { break }
        }
        if out.count < n {
            // nothing similar enough: songs the listener likes / played recently-ish
            let taken = Set(out.map { $0.id })
            let fill = lib.tracks.filter { !inSet.contains($0.id) && !taken.contains($0.id) }
                .map { (draw(weight($0.id, taste) * (taste.seenRecs.contains($0.id) ? 0.15 : 1.0)), $0) }
                .sorted { $0.0 > $1.0 }
            for (_, t) in fill {
                let k = artistOf(t)
                if per[k, default: 0] >= 3 { continue }
                per[k, default: 0] += 1
                out.append(t)
                if out.count >= n { break }
            }
        }
        return out.shuffled()
    }

    /* ---------------- flow (Smart Shuffle) ---------------- */

    private struct Features {
        let artist: String
        let names: Set<String>
        let genres: Set<String>
        let words: Set<String>
        let year: Int?
    }

    private static func features(_ t: Track) -> Features {
        Features(
            artist: artistOf(t),
            names: Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }),
            genres: Set(genresOf(t)),
            words: Set(genreWords(t)),
            year: t.year
        )
    }

    /// How well `b` follows `a`: the same genre counts most, then shared artists, then the era.
    private static func similarity(_ a: Features, _ b: Features) -> Double {
        var s = 0.0
        if !a.genres.isDisjoint(with: b.genres) {
            s += 1.0
        } else if !a.words.isDisjoint(with: b.words) {
            s += 0.55
        }
        if a.artist == b.artist || !a.names.isDisjoint(with: b.names) { s += 0.5 }
        if let ya = a.year, let yb = b.year, ya > 0, yb > 0 {
            s += 0.35 * max(0, 1 - Double(abs(ya - yb)) / 12)
        }
        return s
    }

    /// Orders songs so each one fits the one before it, still random and varied (liked songs a bit
    /// earlier, recently played later) and never the same artist twice in a row when avoidable.
    static func flow(_ tracks: [Track], _ taste: Taste, before: Track?) -> [Track] {
        guard tracks.count > 2 else { return order(tracks, taste, before: before) }
        var pool = tracks.map { (t: $0, f: features($0), w: weight($0.id, taste)) }
        var out: [Track] = []
        out.reserveCapacity(pool.count)
        var prev = before.map(features)
        var prev2: String?
        while !pool.isEmpty {
            // big lists: look at a random handful each step (fast, and keeps it surprising)
            let sample = pool.count <= 80 ? Array(pool.indices) : Array(pool.indices.shuffled().prefix(80))
            var best = sample[0]
            var bestScore = -1.0
            for i in sample {
                let c = pool[i]
                var score = draw(c.w)
                if let p = prev {
                    score *= 0.25 + similarity(p, c.f)
                    if c.f.artist == p.artist { score *= 0.05 }
                }
                if let a2 = prev2, c.f.artist == a2 { score *= 0.3 }
                if score > bestScore {
                    bestScore = score
                    best = i
                }
            }
            let pick = pool.remove(at: best)
            prev2 = prev?.artist
            prev = pick.f
            out.append(pick.t)
        }
        return out
    }

    /// Puts each recommended song in the gap whose neighbours it fits best (spread out, not next to
    /// the same artist).
    static func fitIn(_ list: [Track], _ recs: [Track], before: Track?) -> [Track] {
        guard !list.isEmpty, !recs.isEmpty else { return list + recs }
        let lf = list.map(features)
        let bf = before.map(features)
        var used = Set<Int>()
        var slots: [Int: [Track]] = [:]
        let spaced = list.count >= recs.count * 2
        for r in recs {
            let rf = features(r)
            var best = -1
            var bestScore = -Double.infinity
            for g in 0...list.count {
                if used.contains(g) { continue }
                if spaced && (used.contains(g - 1) || used.contains(g + 1)) { continue }
                let left = g == 0 ? bf : lf[g - 1]
                let right = g < list.count ? lf[g] : nil
                var s = Double.random(in: 0..<0.3)
                if let l = left {
                    s += similarity(l, rf)
                    if l.artist == rf.artist { s -= 0.8 }
                }
                if let rt = right {
                    s += similarity(rf, rt)
                    if rt.artist == rf.artist { s -= 0.8 }
                }
                if s > bestScore {
                    bestScore = s
                    best = g
                }
            }
            if best < 0 { best = list.count }
            used.insert(best)
            slots[best, default: []].append(r)
        }
        var out: [Track] = []
        out.reserveCapacity(list.count + recs.count)
        for g in 0...list.count {
            out += slots[g] ?? []
            if g < list.count { out.append(list[g]) }
        }
        return out
    }

    /// How many new songs to mix into a list: one for one in short lists, else one for every two.
    static func smartCount(_ len: Int) -> Int { min(len <= 12 ? max(len, 4) : (len + 1) / 2, 80) }

    /// Spreads the recommendations evenly through the list (the first after song 1 or 2).
    static func mixIn(_ rest: [Track], _ recs: [Track]) -> [Track] {
        guard !recs.isEmpty else { return rest }
        let n = rest.count, k = recs.count
        var it = recs.makeIterator()
        var out: [Track] = []
        var placed = 0
        for (i, t) in rest.enumerated() {
            out.append(t)
            while placed < k && (placed + 1) * n <= (i + 1) * k {
                if let r = it.next() { out.append(r) }
                placed += 1
                if n >= k { break }
            }
        }
        while let r = it.next() { out.append(r) }
        return out
    }
}
