import Foundation

/// A string pre-processed once so each keystroke only does byte comparisons.
struct Searchable {
    let lower: [UInt8]
    let starts: [Bool]  // true where a word begins

    init(_ s: String) {
        let orig = Array(s.utf8)
        let low = Array(s.lowercased().utf8)
        var st = [Bool](repeating: false, count: low.count)
        let same = orig.count == low.count
        for i in 0..<low.count {
            if i == 0 { st[i] = true; continue }
            let p = low[i - 1]
            if p == 32 || p == 45 || p == 95 || p == 46 || p == 47 {
                st[i] = true
            } else if same, orig[i] >= 65, orig[i] <= 90, orig[i - 1] >= 97, orig[i - 1] <= 122 {
                st[i] = true  // camelCase boundary
            }
        }
        lower = low
        starts = st
    }
}

/// "Turn Off: Lights" → turn, off, lights.
func matchWords(_ s: String) -> [[UInt8]] { MessagesProvider.words(s).map { Array($0.utf8) } }

/// Every typed word starts one of `words`. For long names, where skipping letters would match nearly everything.
func wordsMatch(_ q: [[UInt8]], _ words: [[UInt8]]) -> Bool {
    q.allSatisfy { t in words.contains { $0.starts(with: t) } }
}

/// The parts of `title` that `query` matched, for picking out in bold: whole typed words where they appear
/// (starts of words first), otherwise the scattered letters.
func matchedRanges(_ query: String, in title: String) -> [NSRange] {
    let text = title as NSString
    let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    func startsWord(_ i: Int) -> Bool {
        guard i > 0, let before = Unicode.Scalar(text.character(at: i - 1)), let here = Unicode.Scalar(text.character(at: i)) else { return true }
        return !CharacterSet.alphanumerics.contains(before)
            || (CharacterSet.uppercaseLetters.contains(here) && CharacterSet.lowercaseLetters.contains(before))
    }
    func find(_ word: String) -> NSRange? {
        var from = 0, anywhere: NSRange?
        while from < text.length {
            let r = text.range(of: word, options: options, range: NSRange(location: from, length: text.length - from))
            if r.location == NSNotFound || r.length == 0 { break }
            if startsWord(r.location) { return r }
            anywhere = anywhere ?? r
            from = r.location + 1
        }
        return anywhere
    }
    let words = query.split(separator: " ").map(String.init)
    if let whole = find(words.joined(separator: " ")) { return [whole] }
    let found = words.compactMap(find)
    if found.count == words.count { return found }
    guard words.count == 1 else { return found }

    // "gc" → Google Chrome: letters that start words if that's all of them, else the first that fit.
    let letters = Array(words[0].lowercased().utf16)
    let chars = Array(title.lowercased().utf16)
    guard chars.count == text.length else { return [] }
    for onlyStarts in [true, false] {
        var out: [NSRange] = []
        for i in chars.indices where out.count < letters.count && chars[i] == letters[out.count] && (!onlyStarts || startsWord(i)) {
            out.append(NSRange(location: i, length: 1))
        }
        if out.count == letters.count { return out }
    }
    return []
}

func fuzzyQuery(_ s: String) -> [UInt8] {
    Array(s.lowercased().utf8)
}

/// Subsequence match with bonuses for word starts and consecutive runs.
/// Returns nil when `q` is not a subsequence of the target.
func fuzzyScore(_ q: [UInt8], _ t: Searchable) -> Int? {
    let c = t.lower
    let m = q.count, n = c.count
    if m == 0 { return 0 }
    if m > n { return nil }

    var qi = 0
    for b in c {
        if b == q[qi] {
            qi += 1
            if qi == m { break }
        }
    }
    if qi < m { return nil }

    let neg = Int.min / 2
    let live = neg / 2
    var prev = [Int](repeating: neg, count: n)
    var cur = prev
    for i in 0..<m {
        var gapBest = neg  // best earlier match reached across a gap
        for j in 0..<n {
            if j >= 2 { gapBest = max(gapBest - 1, prev[j - 2] - 3) }
            var v = neg
            if c[j] == q[i] {
                let bonus = 10 + (t.starts[j] ? 30 : 0)
                if i == 0 {
                    v = bonus + (j == 0 ? 20 : 0) - min(j, 10)
                } else {
                    var best = gapBest
                    if j >= 1, prev[j - 1] > live { best = max(best, prev[j - 1] + 25) }
                    if best > live { v = best + bonus }
                }
            }
            cur[j] = v
        }
        swap(&prev, &cur)
    }
    guard let best = prev.max(), best > live else { return nil }
    var score = best - (n - m) / 2
    if c.starts(with: q) { score += (n == m) ? 100 : 50 }
    return score
}
