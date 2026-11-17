import Foundation

/// Smarter shuffle (same rules as the desktop and Android apps):
///  - weighted random order: liked songs a bit earlier, recently played songs later;
///  - the same artist / album never back to back;
///  - Smart Shuffle mixes in similar library songs (same artists / genres), one after every 3 songs.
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
        var scored: [(Double, Track)] = []
        for t in lib.tracks where !inSet.contains(t.id) {
            let a = (artists[artistOf(t)] ?? 0) / count
            let g = genresOf(t).map { (genres[$0] ?? 0) / count }.max() ?? 0
            // "Electro House" ~ "House": half a genre match
            let gw = (genreWords(t).map { (words[$0] ?? 0) / count }.max() ?? 0) * 0.5
            let s = 3 * a + 1.5 * max(g, gw)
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

    static func mixIn(_ rest: [Track], _ recs: [Track]) -> [Track] {
        var it = recs.makeIterator()
        var out: [Track] = []
        for (i, t) in rest.enumerated() {
            out.append(t)
            if i % 3 == 2, let r = it.next() { out.append(r) }
        }
        if rest.count < 3 {
            for _ in 0..<3 {
                if let r = it.next() { out.append(r) }
            }
        }
        return out
    }
}
