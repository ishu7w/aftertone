import Foundation

// Turns timed lines into words, rests and breaks that a clock can follow.
struct LyricScore: Equatable {
    struct Word: Equatable {
        let text: String
        let range: NSRange
        let start: Double
        let end: Double
    }

    enum Pause: Equatable { case none, rest, countdown }

    struct Line: Equatable {
        let text: String
        let start: Double
        let end: Double
        let words: [Word]
        // The lyrics carried their own word times, so words can be lit exactly.
        let exact: Bool
        let pause: Pause
        var isBreak: Bool { pause != .none }
    }

    // A place in the song. Line -1 is the short wait before the first line.
    struct Moment: Hashable {
        var line: Int
        var word: Int
        static let before = Moment(line: -1, word: 0)
    }

    static let countdown = 3.0
    private static let longGap = 6.0
    let lines: [Line]

    init(_ source: [LyricLine] = [], duration: Double = 0) {
        // Translations repeat the time of the line above them. Follow the original.
        let source = source.sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }.reduce(into: [LyricLine]()) { kept, line in
            guard let last = kept.last, last.time == line.time else { return kept.append(line) }
            if last.text.isEmpty { kept[kept.count - 1] = line }
        }
        let texts = source.map { Self.words(in: $0) }
        let weighed = texts.map { Self.weights($0.map(\.text)) }
        let pace = Self.pace(source, weighed)
        var result: [Line] = []

        func pause(from start: Double, to end: Double, last: Bool = false) {
            guard end > start else { return }
            // Neighboring empty lines are one break.
            let from = result.last?.isBreak == true ? result.removeLast().start : start
            result.append(Line(text: "", start: from, end: end, words: [], exact: false,
                               pause: !last && end - from >= Self.countdown ? .countdown : .rest))
        }

        if let first = source.first, first.time >= Self.countdown { pause(from: 0, to: first.time) }
        for (index, line) in source.enumerated() {
            let last = index == source.count - 1
            let end = last ? max(line.time + 4, duration) : source[index + 1].time
            let length = end - line.time
            let words = texts[index]
            guard !words.isEmpty else {
                pause(from: line.time, to: end, last: last)
                continue
            }
            let exact = line.wordOffsets.count == words.count && (line.wordOffsets.last ?? length) < length
            let weights = weighed[index]
            let sung = exact ? min(length, line.wordOffsets.last! + max(0.35, weights.last! * pace * 1.4))
                : Self.sungLength(weight: weights.reduce(0, +), pace: pace, available: length)
            var starts = exact ? line.wordOffsets : []
            if !exact {
                let unit = sung / weights.reduce(0, +)
                var at = 0.0
                for weight in weights { starts.append(at); at += weight * unit }
            }
            let gap = length - sung
            // Many lyrics leave out the instrumental break, so find it from the silence.
            let breaks = gap >= Self.longGap
            let lineEnd = breaks ? line.time + sung + 1 : end
            result.append(Line(text: line.text, start: line.time, end: lineEnd, words: words.indices.map { word in
                Word(text: words[word].text, range: words[word].range, start: line.time + starts[word],
                     end: line.time + (word + 1 < words.count ? starts[word + 1] : sung))
            }, exact: exact, pause: .none))
            if breaks { pause(from: lineEnd, to: end, last: last) }
        }
        lines = result
    }

    func moment(at time: Double) -> Moment {
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if lines[middle].start <= time { lower = middle + 1 } else { upper = middle }
        }
        guard lower > 0 else { return .before }
        let words = lines[lower - 1].words
        return Moment(line: lower - 1, word: max(0, (words.firstIndex { $0.start > time } ?? words.count) - 1))
    }

    func next(after moment: Moment) -> (moment: Moment, time: Double)? {
        if lines.indices.contains(moment.line), moment.word + 1 < lines[moment.line].words.count {
            return (Moment(line: moment.line, word: moment.word + 1), lines[moment.line].words[moment.word + 1].start)
        }
        guard moment.line + 1 < lines.count else { return nil }
        return (Moment(line: moment.line + 1, word: 0), lines[moment.line + 1].start)
    }

    // Whether the Island shows a line now, and when that changes. Lines stay through short rests, hide in long breaks
    // and return just before the voice does.
    func strip(at time: Double) -> (shown: Bool, change: Double?) {
        let lead = 0.5
        func shows(_ index: Int) -> Bool {
            guard lines.indices.contains(index) else { return false }
            switch lines[index].pause {
            case .none: return true
            case .countdown: return false
            case .rest: return index > 0 && index + 1 < lines.count
            }
        }
        let line = moment(at: time + lead).line
        let shown = shows(line)
        let next = ((line + 1)..<max(line + 1, lines.count)).first { shows($0) != shown }
        return (shown, next.map { lines[$0].start - lead })
    }

    // MARK: Words

    private static func words(in line: LyricLine) -> [(text: String, range: NSRange)] {
        let source = line.text as NSString
        var words: [(String, NSRange)] = []
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: .byComposedCharacterSequences) { piece, range, _, _ in
            guard let piece, !piece.allSatisfy(\.isWhitespace) else { return }
            if let last = words.last, NSMaxRange(last.1) == range.location {
                words[words.count - 1] = (last.0 + piece, NSRange(location: last.1.location, length: last.1.length + range.length))
            } else { words.append((piece, range)) }
        }
        words.removeAll { !hasLetters($0.0) }
        guard line.wordOffsets.isEmpty, line.text.unicodeScalars.contains(where: isUnspaced) else { return words }
        // Chinese, Japanese and Thai have no spaces. Ask the system where their words begin.
        return words.flatMap { word -> [(String, NSRange)] in
            guard word.0.unicodeScalars.contains(where: isUnspaced) else { return [word] }
            var starts: [Int] = []
            source.enumerateSubstrings(in: word.1, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
                starts.append(range.location)
            }
            guard starts.count > 1 else { return [word] }
            starts[0] = word.1.location
            return starts.indices.map { index in
                let end = index + 1 < starts.count ? starts[index + 1] : NSMaxRange(word.1)
                let range = NSRange(location: starts[index], length: end - starts[index])
                return (source.substring(with: range), range)
            }
        }
    }

    // Some lyrics carry direction marks and spaces without a width. Nobody can see or sing them.
    private static func hasLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { ![.format, .control].contains($0.properties.generalCategory) }
    }

    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0E7F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: true
        default: false
        }
    }

    // MARK: Pace

    static func syllables(in word: String) -> Int {
        let plain = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let letters = plain.filter(\.isLetter)
        guard let first = letters.unicodeScalars.first else { return word.contains(where: \.isNumber) ? 2 : 1 }
        let vowels: Set<Character>
        switch first.value {
        case 0x61...0x7A: vowels = ["a", "e", "i", "o", "u", "y"]
        case 0x0400...0x04FF: vowels = ["а", "е", "ё", "и", "о", "у", "ы", "э", "ю", "я", "і", "ї", "є"]
        // One written character is close to one syllable in most Indian and East Asian scripts.
        case 0x0900...0x0DFF, 0x0E00...0x0EFF, 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7A3: return max(1, letters.count)
        default: return max(1, Int((Double(letters.count) * 0.45).rounded()))
        }
        var count = 0
        var inside = false
        for letter in letters {
            let vowel = vowels.contains(letter)
            if vowel && !inside { count += 1 }
            inside = vowel
        }
        if first.value <= 0x7A, count > 1 {
            if letters.hasSuffix("e"), !letters.hasSuffix("le"), !letters.hasSuffix("ee") { count -= 1 }
            else if letters.hasSuffix("ed"), !letters.hasSuffix("ted"), !letters.hasSuffix("ded"), !letters.hasSuffix("eed") { count -= 1 }
        }
        return max(1, count)
    }

    // Singers pause at punctuation and hold the last word.
    private static func weights(_ words: [String]) -> [Double] {
        words.enumerated().map { index, word in
            var weight = 0.35 + 0.65 * Double(syllables(in: word))
            if let mark = word.last, ",.;:!?…、。，".contains(mark) { weight += 0.5 }
            if index == words.count - 1 { weight += 0.7 }
            return weight
        }
    }

    // Lines sung back to back show how fast this singer goes. Lines before a pause only look slower.
    private static func pace(_ source: [LyricLine], _ weights: [[Double]]) -> Double {
        let samples = source.indices.dropLast().compactMap { index -> Double? in
            let length = source[index + 1].time - source[index].time
            guard !weights[index].isEmpty, length > 0.4 else { return nil }
            return length / weights[index].reduce(0, +)
        }.sorted()
        guard samples.count >= 4 else { return 0.28 }
        return min(0.6, max(0.12, samples[Int(Double(samples.count - 1) * 0.35)] * 0.95))
    }

    private static func sungLength(weight: Double, pace: Double, available: Double) -> Double {
        let expected = weight * pace
        guard available > expected else { return available }
        // A little spare time is usually a slower delivery. A lot of it is a pause.
        return expected + 0.5 * min(available - expected, expected * 0.5)
    }
}
