import Foundation

/// One earmark segment of a call, as the rule reads it.
public struct CallLine: Sendable, Equatable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// a[a ..< a+length] == b[b ..< b+length]
public struct CallAnchor: Sendable, Equatable {
    public let a: Int
    public let b: Int
    public let length: Int

    public init(a: Int, b: Int, length: Int) {
        self.a = a
        self.b = b
        self.length = length
    }
}

/// Tokens tokenStart ..< tokenEnd of a line share one label.
public struct CallLabelRun: Sendable, Equatable {
    public let isYou: Bool
    public let tokenStart: Int
    public let tokenEnd: Int

    public init(isYou: Bool, tokenStart: Int, tokenEnd: Int) {
        self.isYou = isYou
        self.tokenStart = tokenStart
        self.tokenEnd = tokenEnd
    }
}

public struct CallLabelledSegment: Sendable, Equatable {
    public let isYou: Bool
    public let start: Double
    public let end: Double
    public let text: String

    public init(isYou: Bool, start: Double, end: Double, text: String) {
        self.isYou = isYou
        self.start = start
        self.end = end
        self.text = text
    }
}

/// One flag per 16 ms frame: the microphone heard sound the call audio does not explain.
public struct LocalEvidence: Sendable, Equatable {
    public static let frameSeconds: Double = 256.0 / 16000.0

    public let frames: [Bool]

    public init(frames: [Bool]) { self.frames = frames }

    /// Int(min(max(t, 0) * 16000.0 / 256.0, Double(frames.count - 1))); a NaN t gives 0,
    /// +infinity gives frames.count - 1. Only meaningful when frames is non-empty.
    public func index(_ t: Double) -> Int {
        if t.isNaN { return 0 }
        let clipped = t > 0.0 ? t : 0.0
        let position = min(clipped * 16000.0 / 256.0, Double(frames.count - 1))
        return Int(position)
    }

    /// Double(count of true in frames[index(t0) ... index(t1)]) * frameSeconds;
    /// 0 when frames is empty or index(t1) < index(t0).
    public func seconds(from t0: Double, to t1: Double) -> Double {
        if frames.isEmpty { return 0.0 }
        let first = index(t0)
        let last = index(t1)
        if last < first { return 0.0 }
        var count = 0
        for i in first...last where frames[i] { count += 1 }
        return Double(count) * Self.frameSeconds
    }
}

/// The step 24o text rule: which words of a call line are the user's. The exact
/// rule is apps/ci/call_labels.py, whose fixture the tests match.
public enum CallLabels {
    public static let windowSeconds = 10.0
    public static let minRun = 3
    public static let minYouWords = 3
    public static let minLocalSeconds = 0.5
    public static let localSecondsPerWord = 0.12
    public static let shortAnchor = 5
    public static let padSeconds = 2.0
    public static let wholeLineSecondsPerWord = 0.1
    public static let textOnlyMinWords = 8
    /// anchors() returns [] when (a.count + 1) * (b.count + 1) exceeds this.
    public static let maxCells = 16_000_000

    // MARK: Words

    /// normalize(text).split() of the reference: NFKC, casefold, every scalar
    /// that is not alphanumeric is a separator.
    public static func normalizedWords(_ text: String) -> [String] {
        let folded = text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive], locale: nil)
        var words: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if isAlphanumeric(scalar) {
                current.append(scalar)
            } else if !current.isEmpty {
                words.append(String(current))
                current = String.UnicodeScalarView()
            }
        }
        if !current.isEmpty { words.append(String(current)) }
        return words
    }

    /// Python's str.isalnum for one scalar.
    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return scalar.properties.numericType != nil
        }
    }

    /// Python's text.split(): maximal runs of non-whitespace scalars.
    public static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if InitialPrompt.isPythonWhitespace(scalar) {
                if !current.isEmpty {
                    out.append(String(current))
                    current = String.UnicodeScalarView()
                }
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { out.append(String(current)) }
        return out
    }

    // MARK: Anchors

    /// The reference's anchors(a, b), ascending.
    public static func anchors(_ a: [String], _ b: [String]) -> [CallAnchor] {
        let n = a.count, m = b.count
        if n == 0 || m == 0 { return [] }
        let (cells, overflow) = (n + 1).multipliedReportingOverflow(by: m + 1)
        if overflow || cells > maxCells { return [] }

        var ids: [String: Int32] = [:]
        func id(_ word: String) -> Int32 {
            if let known = ids[word] { return known }
            let next = Int32(ids.count)
            ids[word] = next
            return next
        }
        let ai = a.map(id)
        let bi = b.map(id)

        let width = m + 1
        var best = [Int32](repeating: 0, count: (n + 1) * width)
        var choice = [Int32](repeating: 0, count: (n + 1) * width)
        var previousRun = [Int32](repeating: 0, count: width)
        var currentRun = [Int32](repeating: 0, count: width)
        let minimum = Int32(minRun)

        for i in 1...n {
            let word = ai[i - 1]
            currentRun[0] = 0
            for j in 1...m {
                currentRun[j] = word == bi[j - 1] ? previousRun[j - 1] + 1 : 0
                var v = max(best[(i - 1) * width + j], best[i * width + j - 1])
                var picked: Int32 = 0
                let r = currentRun[j]
                if r >= minimum {
                    var length = minimum
                    while length <= r {
                        let candidate = best[(i - Int(length)) * width + (j - Int(length))] + length
                        if candidate > v {
                            v = candidate
                            picked = length
                        }
                        length += 1
                    }
                }
                best[i * width + j] = v
                if picked != 0 { choice[i * width + j] = picked }
            }
            swap(&previousRun, &currentRun)
        }

        var out: [CallAnchor] = []
        var i = n, j = m
        while i > 0 && j > 0 {
            let c = Int(choice[i * width + j])
            let here = best[i * width + j]
            if c != 0, here == best[(i - c) * width + (j - c)] + Int32(c),
               here > max(best[(i - 1) * width + j], best[i * width + j - 1]) {
                out.append(CallAnchor(a: i - c, b: j - c, length: c))
                i -= c
                j -= c
            } else if best[(i - 1) * width + j] >= best[i * width + j - 1] {
                i -= 1
            } else {
                j -= 1
            }
        }
        return out.reversed()
    }

    // MARK: Lines

    private enum Kind { case matched, unmatched }
    private struct Run {
        let kind: Kind
        let position: Int
        let length: Int
    }

    /// The reference's label_line. `far` must already be sorted as labelCall sorts it.
    public static func labelLine(_ line: CallLine, far: [CallLine],
                                 local: LocalEvidence?) -> (tokens: [String], runs: [CallLabelRun]) {
        let start = line.start
        let end = line.end
        let toks = tokens(line.text)
        if toks.isEmpty { return (toks, []) }

        var a: [String] = []
        var wordToken: [Int] = []
        for (index, token) in toks.enumerated() {
            for word in normalizedWords(token) {
                a.append(word)
                wordToken.append(index)
            }
        }
        var b: [String] = []
        for f in far where f.end >= start - windowSeconds && f.start <= end + windowSeconds {
            b.append(contentsOf: normalizedWords(f.text))
        }
        let found = (!a.isEmpty && !b.isEmpty) ? anchors(a, b) : []

        var runs: [Run] = []
        var p = 0
        for anchor in found {
            if anchor.a > p { runs.append(Run(kind: .unmatched, position: p, length: anchor.a - p)) }
            runs.append(Run(kind: .matched, position: anchor.a, length: anchor.length))
            p = anchor.a + anchor.length
        }
        if p < a.count { runs.append(Run(kind: .unmatched, position: p, length: a.count - p)) }

        func tpos(_ index: Int) -> Double {
            start + (end - start) * Double(index) / Double(max(a.count, 1))
        }

        var you: [Bool] = []
        for run in runs {
            if run.kind == .matched {
                you.append(false)
            } else if let local {
                let seconds = local.seconds(from: tpos(run.position) - padSeconds,
                                            to: tpos(run.position + run.length) + padSeconds)
                you.append(run.length >= minYouWords
                           && seconds >= max(minLocalSeconds, localSecondsPerWord * Double(run.length)))
            } else {
                you.append(run.length >= textOnlyMinWords)
            }
        }
        if found.isEmpty && !a.isEmpty {
            if let local {
                you = [local.seconds(from: start, to: end)
                       >= min(minLocalSeconds, wholeLineSecondsPerWord * Double(a.count))]
            } else {
                you = [a.count >= textOnlyMinWords || b.isEmpty]
            }
        }
        for (r, run) in runs.enumerated() where run.kind == .matched && run.length < shortAnchor {
            let left = r > 0 ? you[r - 1] : false
            let right = r + 1 < runs.count ? you[r + 1] : false
            if left && right { you[r] = true }
        }

        var wordYou = [Bool](repeating: false, count: a.count)
        for (run, y) in zip(runs, you) {
            for x in run.position..<(run.position + run.length) { wordYou[x] = y }
        }
        var yes = [Int](repeating: 0, count: toks.count)
        var count = [Int](repeating: 0, count: toks.count)
        for (word, token) in wordToken.enumerated() {
            if wordYou[word] { yes[token] += 1 }
            count[token] += 1
        }
        var label: [Bool] = []
        for ti in 0..<toks.count {
            if count[ti] > 0 {
                label.append(yes[ti] * 2 > count[ti])
            } else {
                label.append(ti > 0 ? label[ti - 1] : false)
            }
        }
        var out: [CallLabelRun] = []
        var ti = 0
        while ti < toks.count {
            var tj = ti
            while tj < toks.count && label[tj] == label[ti] { tj += 1 }
            out.append(CallLabelRun(isYou: label[ti], tokenStart: ti, tokenEnd: tj))
            ti = tj
        }
        return (toks, out)
    }

    // MARK: Calls

    /// Stable sorts, as the reference's: far by (start, end), mix by start.
    private static func sortedFar(_ far: [CallLine]) -> [CallLine] {
        far.enumerated().sorted { x, y in
            if x.element.start != y.element.start { return x.element.start < y.element.start }
            if x.element.end != y.element.end { return x.element.end < y.element.end }
            return x.offset < y.offset
        }.map(\.element)
    }

    private static func sortedMix(_ mix: [CallLine]) -> [CallLine] {
        mix.enumerated().sorted { x, y in
            x.element.start != y.element.start ? x.element.start < y.element.start : x.offset < y.offset
        }.map(\.element)
    }

    /// The reference's label_call: mix and far in earmark's order; sorts them itself.
    public static func labelCall(mix: [CallLine], far: [CallLine], local: LocalEvidence?) -> [CallLabelledSegment] {
        let sortedFarLines = sortedFar(far)
        var out: [CallLabelledSegment] = []
        for line in sortedMix(mix) {
            let (toks, runs) = labelLine(line, far: sortedFarLines, local: local)
            let n = toks.count
            for run in runs {
                out.append(CallLabelledSegment(
                    isYou: run.isYou,
                    start: line.start + (line.end - line.start) * Double(run.tokenStart) / Double(n),
                    end: line.start + (line.end - line.start) * Double(run.tokenEnd) / Double(n),
                    text: toks[run.tokenStart..<run.tokenEnd].joined(separator: " ")))
            }
        }
        return out
    }

    /// One segment per mix line with at least one token, every one labelled isYou,
    /// text = tokens joined by " ", the line's start and end; mix sorted as labelCall sorts it.
    public static func forced(mix: [CallLine], isYou: Bool) -> [CallLabelledSegment] {
        var out: [CallLabelledSegment] = []
        for line in sortedMix(mix) {
            let toks = tokens(line.text)
            if toks.isEmpty { continue }
            out.append(CallLabelledSegment(isYou: isYou, start: line.start, end: line.end,
                                           text: toks.joined(separator: " ")))
        }
        return out
    }
}
