import Foundation
import Combine

enum SpeechPause {
    static let key = "outgoingSpeechPause"
    static let standard = 1.2
    static let range = 0.3...3.0
    static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return standard }
        return (min(range.upperBound, max(range.lowerBound, value)) * 10).rounded() / 10
    }
}

// Speed is a continuous value. The five names are reference points, not detents.
enum ReadingPace {
    static let key = "outgoingSubtitleReadingSpeed"
    static let balanced = 0.5
    static let names = ["Relaxed", "Comfortable", "Balanced", "Fast", "Very Fast"]

    static func normalized(_ speed: Double) -> Double {
        speed.isFinite ? min(1, max(0, speed)) : balanced
    }
    static func label(_ speed: Double) -> String {
        names[Int((4 * normalized(speed)).rounded())]
    }

    static func seconds(_ text: String, language: String, speed: Double, waiting: Int = 0) -> Double {
        let rate: (characters: Double, words: Double)
        switch language.split(separator: "-").first {
        case "zh": rate = (7.3, 0)
        case "ja": rate = (6.5, 0)
        case "ko": rate = (9.5, 3.1)
        case "es": rate = (17.5, 3.35)
        case "pt": rate = (17, 3.25)
        default: rate = (16.5, 3.25)
        }
        let words = text.split(whereSeparator: \.isWhitespace).count
        let punctuation = text.filter { ",;:，、；：—".contains($0) }.count
        let sentences = text.filter { ".!?。！？".contains($0) }.count
        let load = max(Double(text.count) / rate.characters,
                       rate.words > 0 ? Double(words) / rate.words : 0)
        let complexity = Double(min(5, punctuation + max(0, sentences - 1))) * 0.16
        let s = normalized(speed)
        let scale = pow(1.65, 1 - 2 * s)
        // Use the first waiting cue to spend a little less time on the
        // current one. Otherwise even a small, steady mismatch accumulates
        // several whole sentences of lag before catch-up can begin.
        let pressure = max(0.40, 1 / (1 + 0.21 * Double(max(0, waiting))))
        let minimum = 1.68 - 1.18 * s
        let maximum = 9.2 - 5.6 * s
        return min(maximum, max(minimum, (0.38 + load + complexity) * scale * pressure))
    }
}

struct OutgoingCue: Equatable {
    let id: Int
    var original: String
    var translation: String
    let language: String
    var style: CaptionStyle
    var stamp: Double?
    var page = 0
    var lastID: Int
    var final: Bool
    init(id: Int, original: String, translation: String, language: String,
         final: Bool = true, stamp: Double? = nil, style: CaptionStyle = CaptionStyle()) {
        self.style = style
        self.id = id
        self.lastID = id
        self.original = original
        self.translation = translation
        self.language = language
        self.stamp = stamp
        self.final = final
    }

    // Weight wide scripts and reserve extra space for explicit line breaks.
    // Budget for the actual 1110 x 301 text region of the camera compositor.
    private static func width(_ c: Character) -> Int {
        c.isNewline ? 40 : (c.isASCII || c.isWhitespace || c.isLatinLetter ? 1 : 2)
    }
    private static func width(_ text: String) -> Int {
        text.reduce(0) { $0 + width($1) }
    }
    // Split near balanced clause boundaries first, then word boundaries.
    // Foundation also finds token boundaries in scripts without spaces.
    private static func partition(_ text: String, pages: Int) -> [String] {
        var breaks = Set<String.Index>()
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
            _, range, _, _ in breaks.insert(range.lowerBound)
        }
        var result = [String]()
        var start = text.startIndex
        var remaining = text.count
        for left in (2...pages).reversed() {
            let goal = max(1, remaining / left)
            let maximum = min(max(0, remaining - left + 1), goal + max(2, goal / 3))
            var end = start, cut = start, best = Int.max, consumed = 0
            for n in 0..<maximum {
                let c = text[end]
                end = text.index(after: end)
                let size = n + 1
                guard size >= max(1, goal * 2 / 3) else { continue }
                let penalty: Int
                if ".!?。！？;；，,、:：".contains(c) { penalty = 0 }
                else if c.isWhitespace || breaks.contains(end) { penalty = goal }
                else { penalty = 2 * goal }
                let score = penalty + abs(size - goal)
                if score < best { best = score; cut = end; consumed = size }
            }
            result.append(String(text[start..<cut]))
            start = cut
            remaining -= consumed
        }
        result.append(String(text[start...]))
        return result
    }

    private var scale: Double { min(1.25, pow(39 / max(22,style.size), 1.75)) }
    private var targetBudget: Int { max(24, Int(88 * scale)) }
    private var sourceBudget: Int { max(40, Int(160 * scale)) }

    var pages: [Self] {
        let targetCount = (Self.width(translation) + targetBudget - 1) / targetBudget
        let sourceCount = style.bilingual ? (Self.width(original) + sourceBudget - 1) / sourceBudget : 1
        let count = min(max(targetCount, sourceCount), max(1, translation.count))
        guard count > 1 else { return [self] }
        let a = Self.partition(original, pages: count)
        let b = Self.partition(translation, pages: count)
        return (0..<count).map { i in
            var cue = self
            cue.page += i
            cue.original = a[i]
            cue.translation = b[i]
            return cue
        }
    }

    // Under pressure place adjacent short, complete phrases on the same frame.
    mutating func appendIfShort(_ other: Self) -> Bool {
        guard page == 0, other.page == 0, other.id > lastID, language == other.language,
              Self.width(original) + Self.width(other.original) <= min(78,sourceBudget),
              Self.width(translation) + Self.width(other.translation) <= min(72,targetBudget) else { return false }
        original += " " + other.original
        translation += " " + other.translation
        lastID = other.lastID
        return true
    }
}

private extension Character {
    var isLatinLetter: Bool { isLetter && unicodeScalars.first.map { $0.value < 0x250 } == true }
}

// Pure, monotonic-clock state machine. The translation lane already serializes
// jobs by card ID. Only the editable hypothesis can be replaced in this FIFO.
struct SubtitleTimeline {
    private(set) var visible: OutgoingCue?
    private var completed = [OutgoingCue]()
    private var head = 0
    private var sealedThrough = -1
    private var draft: OutgoingCue?
    private var draftSince = 0.0
    // Keep whole hypotheses for translation/history. The camera advances only
    // past pages actually shown. Rewind to the first page a revision changes.
    private var readPages = [OutgoingCue]()
    private var holdingPage = false
    private mutating func unread(_ cue: OutgoingCue) -> OutgoingCue {
        var source = cue.original[...], target = cue.translation[...]
        var count = 0
        for page in readPages {
            guard page.id == cue.id, source.hasPrefix(page.original),
                  target.hasPrefix(page.translation), target.count > page.translation.count else { break }
            source = source.dropFirst(page.original.count)
            target = target.dropFirst(page.translation.count)
            count += 1
        }
        readPages.removeLast(readPages.count-count)
        var rest = cue
        rest.original = String(source)
        rest.translation = String(target)
        rest.page = count
        return rest
    }
    private var lastChange = 0.0
    private var finalizedAt = 0.0
    var speed = ReadingPace.balanced
    var idleLimit = 6.0
    var holdUntilIdle = false
    var waiting: Int { completed.count - head }

    mutating func offer(_ cue: OutgoingCue, at now: Double) {
        guard cue.id > sealedThrough, !cue.translation.isEmpty else { return }
        if cue.final {
            sealedThrough = cue.id
            if let draft, draft.id <= cue.id { self.draft = nil }
            if holdingPage, let current = visible, current.id == cue.id {
                readPages.append(current)
            }
            let rest = unread(cue)
            if holdingPage && readPages.last == visible {
                visible?.final = true
                finalizedAt = lastChange
            }
            holdingPage = false
            readPages.removeAll(keepingCapacity: true)
            completed.append(contentsOf: rest.pages)
        } else {
            if let draft, cue.id < draft.id { return }
            if draft?.id != cue.id { draftSince = now }
            draft = cue
        }
        advance(to: now)
    }

    @discardableResult mutating func revise(id: Int, source: String) -> Bool {
        guard let draft, draft.id == id, !source.hasPrefix(draft.original) else { return false }
        self.draft = nil
        return true
    }

    mutating func interrupt(id: Int, at now: Double) {
        if draft?.id == id { draft = nil }
        if visible?.id == id {holdingPage=false; readPages.removeAll()}
        if visible?.id == id && visible?.final == false {
            visible?.final = true
            finalizedAt = now
        }
    }

    private var draftReady: Double? {
        guard let draft else { return nil }
        if let visible, !visible.final, visible.id == draft.id {
            if holdingPage { return readUntil }
            // Appending words is easy to follow. Give a rephrased translation
            // longer to settle before asking the reader to start over.
            let stem = visible.translation.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            let expands = !stem.isEmpty && draft.translation.hasPrefix(stem)
            return lastChange + (expands ? 0.38 : 0.78)
        }
        let words = draft.original.split(whereSeparator: \.isWhitespace).count
        let substantial = words >= 4 || draft.original.count >= 19 ||
            (words <= 1 && draft.original.filter { !$0.isASCII }.count >= 6)
        return draftSince + (substantial ? 0 : 0.78)
    }

    private var readUntil: Double {
        guard let visible else { return 0 }
        let duration = ReadingPace.seconds(visible.translation, language: visible.language,
                                          speed: speed, waiting: waiting + (draft == nil ? 0 : 1))
        // A verbatim partial earns some reading credit. A changed final always
        // gets a complete reading interval starting when that text actually appeared.
        return max(lastChange + duration, finalizedAt + duration * 0.65)
    }

    var deadline: Double? {
        if waiting > 0 {
            if let visible, visible.final { return readUntil }
            return 0
        }
        if let ready = draftReady {
            return visible?.final == true ? max(readUntil, ready) : ready
        }
        guard let visible, visible.final, idleLimit > 0 else { return nil }
        if holdUntilIdle {return max(readUntil,finalizedAt+idleLimit)}
        return max(readUntil, min(finalizedAt + idleLimit, readUntil + 0.65))
    }

    mutating func advance(to now: Double) {
        guard let deadline, now >= deadline else { return }
        if waiting > 0 {
            var next = completed[head]
            head += 1
            if waiting >= 2 {
                // Very fast, short utterances can occupy a single readable
                // line together. The width cap still applies at every pace.
                let limit = waiting >= 7 ? 4 : 2
                for _ in 0..<limit where head < completed.count {
                    guard next.appendIfShort(completed[head]) else { break }
                    head += 1
                }
            }
            if head == completed.count || (head >= 64 && head * 2 >= completed.count) {
                completed.removeFirst(head)
                head = 0
            }
            show(next, at: now)
        } else if let draft {
            if holdingPage, let visible { readPages.append(visible) }
            let pages = unread(draft).pages
            holdingPage = pages.count > 1
            if !holdingPage { self.draft = nil }
            show(pages[0], at: now)
        } else {
            visible = nil
        }
    }

    private mutating func show(_ cue: OutgoingCue, at now: Double) {
        if visible?.id != cue.id || visible?.translation != cue.translation || visible?.page != cue.page {
            lastChange = now
        }
        if cue.final { finalizedAt = now }
        visible = cue
    }
}

// One cancellable wake-up per presentation deadline. No per-frame SwiftUI
// updates, waits in recognition callbacks or timers while the queue is idle.
@MainActor final class SubtitlePresenter: ObservableObject {
    @Published private(set) var visible: OutgoingCue?
    @Published private(set) var speed: Double
    @Published private(set) var pauseDuration: Double
    var onChange: ((OutgoingCue?, Bool) -> Void)?
    private let defaults: UserDefaults?
    private var timeline = SubtitleTimeline()
    private var wake: Task<Void, Never>?
    private var scheduled: Double?

    init(defaults: UserDefaults? = nil, idleLimit: Double = 6, holdUntilIdle: Bool = false) {
        self.defaults = defaults
        pauseDuration = SpeechPause.normalized(defaults?.object(forKey: SpeechPause.key) as? Double ?? SpeechPause.standard)
        let value = defaults?.object(forKey: ReadingPace.key) as? Double ?? ReadingPace.balanced
        speed = ReadingPace.normalized(value)
        timeline.speed = speed
        timeline.idleLimit = idleLimit
        timeline.holdUntilIdle = holdUntilIdle
    }
    deinit { wake?.cancel() }

    func setPause(_ value: Double) {
        let new = SpeechPause.normalized(value)
        guard new != pauseDuration else { return }
        pauseDuration = new
        defaults?.set(new, forKey: SpeechPause.key)
    }
    func restoreDefaults() {
        setPause(SpeechPause.standard)
        setSpeed(ReadingPace.balanced)
    }
    func setSpeed(_ value: Double) {
        let new = ReadingPace.normalized(value)
        guard speed != new else { return }
        speed = new
        defaults?.set(new, forKey: ReadingPace.key)
        timeline.speed = new
        refresh()
    }
    func setIdleLimit(_ value: Double) {
        timeline.idleLimit = value
        refresh()
    }
    func offer(_ cue: OutgoingCue) {
        timeline.offer(cue, at: clockNow())
        refresh()
    }
    func revise(id: Int, source: String) {
        if timeline.revise(id: id, source: source) { refresh() }
    }
    func interrupt(id: Int) {
        timeline.interrupt(id: id, at: clockNow())
        refresh()
    }
    func clear() {
        wake?.cancel()
        wake = nil
        scheduled = nil
        let hold = timeline.holdUntilIdle
        let limit = timeline.idleLimit
        timeline = SubtitleTimeline()
        timeline.idleLimit = limit
        timeline.holdUntilIdle = hold
        timeline.speed = speed
        if visible != nil { visible = nil; onChange?(nil, false) }
    }
    private func refresh() {
        let now = clockNow()
        timeline.advance(to: now)
        if visible != timeline.visible {
            let previous = visible
            visible = timeline.visible
            if previous?.translation != visible?.translation || previous?.original != visible?.original {
                onChange?(visible, previous?.id != visible?.id || previous?.page != visible?.page)
            }
        }
        let deadline = timeline.deadline
        guard deadline != scheduled else { return }
        wake?.cancel()
        wake = nil
        scheduled = deadline
        guard let deadline else { return }
        wake = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline - clockNow()))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.scheduled = nil
            self.refresh()
        }
    }
}
