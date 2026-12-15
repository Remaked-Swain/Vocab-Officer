import Foundation

/// Surface shape of a choice label. A distractor whose shape differs from the
/// answer's (a noun among `~하다` verbs) can be eliminated without knowing the
/// word, so matching shapes rank first.
public enum ChoiceSurfaceForm: Sendable, Equatable {
    case nominal
    case predicate
    case adnominal
    case adverbial
    case phrase
    case unclassified

    private static let koreanAdnominalEndings: Set<Character> = [
        "한", "인", "는", "운", "된", "은", "던", "린", "진", "난", "할", "될", "의", "적"
    ]
    private static let koreanAdverbialEndings: Set<Character> = ["히", "게"]
    private static let englishSuffixForms: [(suffix: String, form: ChoiceSurfaceForm)] = [
        ("ly", .adverbial),
        ("tion", .nominal), ("sion", .nominal), ("ment", .nominal), ("ness", .nominal),
        ("ity", .nominal), ("ance", .nominal), ("ence", .nominal), ("ism", .nominal),
        ("ship", .nominal),
        ("ous", .adnominal), ("ful", .adnominal), ("ive", .adnominal), ("able", .adnominal),
        ("ible", .adnominal), ("less", .adnominal), ("ical", .adnominal), ("ic", .adnominal),
        ("al", .adnominal), ("ish", .adnominal),
        ("ize", .predicate), ("ise", .predicate), ("ify", .predicate), ("ate", .predicate)
    ]

    /// Classifies by the visible ending: Korean meanings by their final
    /// syllable (`~다` predicate, `~한/~인/~적` adnominal, `~히/~게` adverbial,
    /// otherwise nominal); English headwords by derivational suffix.
    init(classifying text: String) {
        let core = DistractorCandidate.removingParentheticals(from: text)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard let last = core.last else {
            self = .unclassified
            return
        }
        guard !Self.containsHangul(core) else {
            self = Self.koreanForm(endingWith: last)
            return
        }
        let lowered = core.lowercased()
        guard !lowered.contains(" ") else {
            self = .phrase
            return
        }
        self = Self.englishSuffixForms.first { lowered.hasSuffix($0.suffix) }?.form ?? .unclassified
    }

    private static func koreanForm(endingWith last: Character) -> ChoiceSurfaceForm {
        if last == "다" { return .predicate }
        if koreanAdnominalEndings.contains(last) { return .adnominal }
        if koreanAdverbialEndings.contains(last) { return .adverbial }
        return .nominal
    }

    private static func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }
}

/// One word as a possible multiple-choice option, with the features the
/// selector compares precomputed once per session.
public struct DistractorCandidate: Sendable, Identifiable {
    public let id: UUID
    public let label: String
    let labelKey: String
    let meaningKeys: Set<String>
    let form: ChoiceSurfaceForm
    let labelLength: Int
    let partCount: Int

    /// - Parameters:
    ///   - labelParts: the values the label shows (split meanings for
    ///     English→Korean, the headword for Korean→English); the first one
    ///     decides the surface form.
    ///   - meanings: the word's split Korean meanings. Two words sharing one
    ///     (parentheticals ignored) are never options of the same question,
    ///     so a question cannot have two correct answers in either direction.
    public init(id: UUID, label: String, labelParts: [String], meanings: [String]) {
        self.id = id
        self.label = label
        labelKey = AnswerJudge.normalized(label)
        meaningKeys = Set(meanings.map(Self.meaningKey).filter { !$0.isEmpty })
        form = ChoiceSurfaceForm(classifying: labelParts.first ?? label)
        labelLength = label.count
        partCount = max(labelParts.count, 1)
    }

    static func meaningKey(_ meaning: String) -> String {
        let stripped = AnswerJudge.normalized(removingParentheticals(from: meaning))
        return stripped.isEmpty ? AnswerJudge.normalized(meaning) : stripped
    }

    static func removingParentheticals(from text: String) -> String {
        var result = ""
        var depth = 0
        for character in text {
            switch character {
            case "(", "（", "[", "［":
                depth += 1
            case ")", "）", "]", "］":
                depth = max(depth - 1, 0)
            default:
                if depth == 0 { result.append(character) }
            }
        }
        return result
    }
}

/// Chooses multiple-choice distractors that look like the answer, so a
/// correct pick reflects recognising the meaning rather than eliminating
/// options by part of speech, length or meaning count.
public struct DistractorSelector: Sendable {
    public static let distractorCount = 3

    public init() {}

    /// Up to `distractorCount` candidates, most similar first; equal
    /// similarity (and the dissimilar fill-in when similar ones run out)
    /// follows a stable hash of `seed`, so a session always gets the same
    /// options. Candidates sharing a meaning with the target, or a label with
    /// a better-ranked candidate, are skipped. O(pool) per call.
    public func distractors(
        for target: DistractorCandidate,
        from pool: [DistractorCandidate],
        seed: String
    ) -> [DistractorCandidate] {
        var bestByLabel: [String: RankedCandidate] = [:]
        for candidate in pool where candidate.id != target.id {
            guard candidate.labelKey != target.labelKey,
                  candidate.meaningKeys.isDisjoint(with: target.meaningKeys) else { continue }
            let ranked = RankedCandidate(
                candidate: candidate,
                similarity: Self.similarity(of: candidate, to: target),
                seededRank: StableHash.fnv1a("\(seed)-\(candidate.id.uuidString)")
            )
            if let existing = bestByLabel[candidate.labelKey], !ranked.precedes(existing) { continue }
            bestByLabel[candidate.labelKey] = ranked
        }

        var selected: [RankedCandidate] = []
        for ranked in bestByLabel.values {
            let index = selected.firstIndex { ranked.precedes($0) } ?? selected.endIndex
            guard index < Self.distractorCount else { continue }
            selected.insert(ranked, at: index)
            if selected.count > Self.distractorCount { selected.removeLast() }
        }
        return selected.map(\.candidate)
    }

    /// Surface form dominates (4), then label length (2 within a quarter of
    /// the longer label, 1 within half), then meaning count (1, capped at 3).
    static func similarity(of candidate: DistractorCandidate, to target: DistractorCandidate) -> Int {
        var score = 0
        if candidate.form == target.form { score += 4 }
        let longer = max(candidate.labelLength, target.labelLength)
        let difference = abs(candidate.labelLength - target.labelLength)
        if difference <= max(1, longer / 4) {
            score += 2
        } else if difference <= max(2, longer / 2) {
            score += 1
        }
        if min(candidate.partCount, 3) == min(target.partCount, 3) { score += 1 }
        return score
    }

    private struct RankedCandidate {
        let candidate: DistractorCandidate
        let similarity: Int
        let seededRank: UInt64

        /// Total order, so iteration order never changes the result.
        func precedes(_ other: RankedCandidate) -> Bool {
            if similarity != other.similarity { return similarity > other.similarity }
            if seededRank != other.seededRank { return seededRank < other.seededRank }
            return candidate.id.uuidString < other.candidate.id.uuidString
        }
    }
}

/// 64-bit FNV-1a: a process-independent hash for seeded, reproducible order
/// (Swift's `Hasher` is randomly seeded per launch).
public enum StableHash {
    public static func fnv1a(_ value: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }
}
