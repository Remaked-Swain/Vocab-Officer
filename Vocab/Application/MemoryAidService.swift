import Foundation
import Security
import SwiftData

enum MemoryAidModel: String, CaseIterable, Identifiable {
    case gemini38Flash = "gemini-3.8-flash"
    case gemini35FlashLite = "gemini-3.5-flash-lite"
    case gemini31FlashLite = "gemini-3.1-flash-lite"

    static let defaultModel: MemoryAidModel = .gemini35FlashLite
    private static let legacyGemini35Flash = "gemini-3.5-flash"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini38Flash:
            "Gemini 3.8 Flash"
        case .gemini35FlashLite:
            "Gemini 3.5 Flash-Lite"
        case .gemini31FlashLite:
            "Gemini 3.1 Flash-Lite"
        }
    }

    var summary: String {
        switch self {
        case .gemini38Flash:
            "높은 품질 · 호출 한도 주의"
        case .gemini35FlashLite:
            "빠른 응답 · 기본 권장"
        case .gemini31FlashLite:
            "장애 시 경량 대체 모델"
        }
    }

    var fallbackModels: [MemoryAidModel] {
        switch self {
        case .gemini38Flash:
            [.gemini35FlashLite, .gemini31FlashLite]
        case .gemini35FlashLite:
            [.gemini31FlashLite]
        case .gemini31FlashLite:
            [.gemini35FlashLite]
        }
    }

    static func resolve(storedRawValue: String) -> MemoryAidModel {
        if storedRawValue == legacyGemini35Flash {
            return .gemini38Flash
        }
        return MemoryAidModel(rawValue: storedRawValue) ?? defaultModel
    }
}

struct WordMemoryAid: Equatable {
    let markdown: String
    let generatedAt: Date
    let source: Source
    let model: MemoryAidModel

    enum Source: Equatable {
        case cached
        case generated
    }
}

enum MemoryAidProgressStage: Equatable {
    case preparing
    case checkingCache
    case checkingQuota(model: MemoryAidModel)
    case quotaCoolingDown(model: MemoryAidModel, retryAfter: Date)
    case requesting(attempt: Int)
    case waitingToRetry
    case switchingModel(from: MemoryAidModel, to: MemoryAidModel)
    case validating(attempt: Int)
    case improvingQuality(attempt: Int)
    case saving
    case completedFromCache
    case completedGenerated

    var title: String {
        switch self {
        case .preparing:
            "요청 준비 중"
        case .checkingCache:
            "저장된 암기 도움 확인 중"
        case .checkingQuota:
            "API 호출 가능 여부 확인 중"
        case .quotaCoolingDown:
            "API 호출 대기 필요"
        case .requesting:
            "Gemini에 요청 중"
        case .waitingToRetry:
            "일시 오류 후 재시도 대기 중"
        case .switchingModel:
            "가벼운 모델로 전환 중"
        case .validating:
            "응답 품질 확인 중"
        case .improvingQuality:
            "응답 품질 보정 중"
        case .saving:
            "암기 도움 저장 중"
        case .completedFromCache:
            "저장된 암기 도움 불러옴"
        case .completedGenerated:
            "암기 도움 생성 완료"
        }
    }

    var detail: String {
        switch self {
        case .preparing:
            return "API 키와 단어 정보를 확인하고 있습니다."
        case .checkingCache:
            return "이미 생성된 결과가 있는지 먼저 확인합니다."
        case .checkingQuota(let model):
            return "\(model.displayName)의 최근 호출 제한 상태를 확인합니다."
        case .quotaCoolingDown(let model, let retryAfter):
            return "\(model.displayName)은 현재 호출 제한 대기 중입니다. \(retryAfter.formatted(date: .omitted, time: .shortened)) 이후 다시 시도할 수 있습니다."
        case .requesting(let attempt):
            return attempt == 1 ? "단어와 뜻을 바탕으로 암기 도움을 요청합니다." : "\(attempt)번째 요청을 보내고 있습니다."
        case .waitingToRetry:
            return "네트워크 또는 서버 응답이 불안정해 잠시 후 다시 시도합니다."
        case .switchingModel(let from, let to):
            return "\(from.displayName)을 사용할 수 없어 \(to.displayName)로 다시 시도합니다."
        case .validating(let attempt):
            return attempt == 1 ? "응답 형식과 가독성 기준을 검사합니다." : "\(attempt)번째 응답의 품질을 검사합니다."
        case .improvingQuality(let attempt):
            return "\(attempt)번째 응답이 기준에 부족해 더 읽기 쉬운 형식으로 다시 요청합니다."
        case .saving:
            return "다음에 바로 열 수 있도록 결과를 저장합니다."
        case .completedFromCache:
            return "새 요청 없이 저장된 결과를 표시합니다."
        case .completedGenerated:
            return "생성된 결과를 화면에 표시합니다."
        }
    }
}

typealias MemoryAidProgressHandler = @MainActor (MemoryAidProgressStage) -> Void

enum MemoryAidError: LocalizedError {
    case missingAPIKey
    case invalidResponse
    case emptyResponse
    case requestTimedOut
    case rateLimited(model: MemoryAidModel, retryAfter: Date?)
    case modelUnavailable(model: MemoryAidModel)
    case temporarilyUnavailable(model: MemoryAidModel)
    case providerError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "설정에서 Gemini API 키를 먼저 입력하세요."
        case .invalidResponse:
            "암기 도움 응답 형식을 해석하지 못했습니다."
        case .emptyResponse:
            "암기 도움 내용을 받지 못했습니다."
        case .requestTimedOut:
            "Gemini 응답 대기 시간이 길어 요청을 중단했습니다. 잠시 후 다시 시도하세요."
        case .rateLimited(let model, let retryAfter):
            if let retryAfter {
                "\(model.displayName)의 API 호출 한도에 일시적으로 걸렸습니다. \(retryAfter.formatted(date: .omitted, time: .shortened)) 이후 다시 시도하세요."
            } else {
                "\(model.displayName)의 API 호출 한도에 일시적으로 걸렸습니다. 잠시 후 다시 시도하거나 설정에서 더 가벼운 모델을 선택하세요."
            }
        case .modelUnavailable(let model):
            "\(model.displayName)을 현재 사용할 수 없습니다. 다른 Gemini 모델로 자동 전환하지 못했습니다."
        case .temporarilyUnavailable(let model):
            "\(model.displayName)의 응답이 일시적으로 불안정합니다. 잠시 후 다시 시도하세요."
        case .providerError(let message):
            message
        }
    }

    static func userFacingMessage(for error: Error) -> String {
        if let memoryAidError = error as? MemoryAidError {
            return memoryAidError.errorDescription ?? "암기 도움 생성 중 문제가 발생했습니다."
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "Gemini 응답 대기 시간이 길어 요청을 중단했습니다. 잠시 후 다시 시도하세요."
            case .notConnectedToInternet, .networkConnectionLost:
                return "네트워크 연결이 불안정합니다. 인터넷 상태를 확인한 뒤 다시 시도하세요."
            case .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost:
                return "Gemini 서버에 연결하지 못했습니다. 잠시 후 다시 시도하세요."
            case .badServerResponse:
                return "Gemini 서버 응답이 일시적으로 불안정합니다. 잠시 후 다시 시도하세요."
            default:
                return "암기 도움 생성 중 네트워크 문제가 발생했습니다. 잠시 후 다시 시도하세요."
            }
        }

        return "암기 도움 생성 중 문제가 발생했습니다. 잠시 후 다시 시도하세요."
    }
}

enum MemoryAidRequestPolicy {
    static let requestTimeout: TimeInterval = 45
    static let defaultRateLimitCooldown: TimeInterval = 90
    static let qualityRetryBudget: Duration = .seconds(10)
    static let maxQualityAttempts = 3
    static let maxOutputTokens = 850
    static let transientRetryDelays: [Duration] = [
        .milliseconds(350),
        .seconds(1)
    ]

    static func shouldRetryHTTPStatus(_ statusCode: Int) -> Bool {
        statusCode == 408 || ((500...599).contains(statusCode) && statusCode != 503)
    }

    static func shouldRetry(error: Error) -> Bool {
        if let memoryAidError = error as? MemoryAidError {
            if case .requestTimedOut = memoryAidError {
                return true
            }
        }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet, .dnsLookupFailed, .badServerResponse:
            return true
        default:
            return false
        }
    }

    static func shouldTryFallbackModel(after error: Error) -> Bool {
        guard let memoryAidError = error as? MemoryAidError else { return false }
        switch memoryAidError {
        case .requestTimedOut, .rateLimited, .modelUnavailable, .temporarilyUnavailable:
            return true
        default:
            return false
        }
    }
}

struct MemoryAidPromptBuilder {
    static let version = 5

    static func build(for word: WordRecord) -> String {
        """
        You help a Korean learner memorize one English vocabulary item for a Korean public-service exam.
        The learner sees the word, tries to recall its meaning, and only then reads your answer.

        \(subject(of: word))

        \(rules)
        """
    }

    static func repair(for word: WordRecord, invalidOutput: String, rejection: MemoryAidRejection) -> String {
        """
        Your previous memory aid was rejected: \(rejection.instruction)

        \(subject(of: word))

        Rejected answer:
        \(invalidOutput)

        Rewrite it from scratch.

        \(rules)
        """
    }

    private static func subject(of word: WordRecord) -> String {
        """
        Word: \(word.term)
        Meanings: \(word.activeMeanings.map(\.text).joined(separator: ", "))
        """
    }

    /// The content policy of `.claude/rules/memory-aid.md`, shared by the first
    /// request and every repair so the two can never disagree.
    private static let rules = """
        Content rules, most important first:
        1. Accuracy. State only what you are sure of. A wrong origin or meaning is worse than none.
        2. Cover the given meanings only. When they share one core image, put that image in 한줄 기억 so the learner can derive each meaning from it.
        3. Choose the single strategy that fits this word best, trying them in this order, and write only that section:
           - 형태/어원: when the word splits into parts (prefix, root, suffix) that are well established and really lead to the meaning. Show the parts and their meanings.
           - 연상 포인트: otherwise. Describe one concrete scene that shows the meaning. Use a Korean sound cue only when it is close to the real pronunciation and leads to the meaning.
        4. 예문: one short, natural exam-level sentence per clearly different meaning, at most three. Each sentence must contain the word itself, in its given or a regularly inflected form, and make the meaning clear from context. The Korean line translates that sentence.
        5. 비교: only when learners really mix this word up with another one (similar spelling or meaning). Name that one word and the point that tells them apart. Otherwise leave the section out.
        6. Leave out anything generic that would also fit another word. Never write that something is uncertain; omit it.

        Output format:
        - Korean Markdown with these headings in this order, separated by one blank line:

        ## 한줄 기억
        - (one line linking the word to its meaning)

        ## 형태/어원 or ## 연상 포인트
        - (one line)

        ## 예문
        - EN: (sentence)
        - KO: (translation)

        ## 비교 (only when rule 5 applies)
        - (one line)

        - Repeat the EN and KO pair for each further example.
        - Keep every line under 90 characters, plain, and readable at a glance. No bold, numbering, code blocks, ellipses, or text outside the sections.
        """
}

/// Why a generated aid was not accepted, phrased for the repair prompt.
enum MemoryAidRejection: Error, Equatable {
    case malformed
    case strategyCount
    case exampleMissesHeadword

    var instruction: String {
        switch self {
        case .malformed:
            "it did not follow the output format, or a line was a placeholder, too short, or too long."
        case .strategyCount:
            "it must contain exactly one of the sections 형태/어원 and 연상 포인트."
        case .exampleMissesHeadword:
            "every English example must contain the word itself."
        }
    }
}

enum MemoryAidQualityGate {
    private enum Section: String, CaseIterable {
        case hook = "## 한줄 기억"
        case etymology = "## 형태/어원"
        case association = "## 연상 포인트"
        case examples = "## 예문"
        case comparison = "## 비교"
    }

    struct Example: Equatable {
        let english: String
        let korean: String
    }

    struct ParsedMemoryAid: Equatable {
        let hook: String
        let etymology: String?
        let association: String?
        let examples: [Example]
        let comparison: String?

        var normalizedMarkdown: String {
            let exampleLines = examples.flatMap { ["- EN: \($0.english)", "- KO: \($0.korean)"] }
            let sections: [(Section, [String])] = [
                (.hook, ["- \(hook)"]),
                (.etymology, etymology.map { ["- \($0)"] } ?? []),
                (.association, association.map { ["- \($0)"] } ?? []),
                (.examples, exampleLines),
                (.comparison, comparison.map { ["- \($0)"] } ?? [])
            ]
            return sections
                .filter { !$0.1.isEmpty }
                .map { ([$0.0.rawValue] + $0.1).joined(separator: "\n") }
                .joined(separator: "\n\n")
        }
    }

    private static let maximumExampleCount = 3

    /// Accepts a newly written aid for `word` as normalized Markdown. Stricter
    /// than `parsed`, which must keep reading aids stored under older rules.
    static func accept(_ markdown: String, for word: WordRecord) throws(MemoryAidRejection) -> String {
        guard let aid = parsed(markdown) else { throw .malformed }
        guard (aid.etymology == nil) != (aid.association == nil) else { throw .strategyCount }
        guard aid.examples.allSatisfy({ MemoryAidHeadwordMatcher.contains(word.term, in: $0.english) }) else {
            throw .exampleMissesHeadword
        }
        return aid.normalizedMarkdown
    }

    /// Reads any stored aid. Every section except 한줄 기억 and 예문 is optional,
    /// so aids written with the former five fixed sections stay readable.
    static func parsed(_ markdown: String) -> ParsedMemoryAid? {
        guard markdown.count <= 1_600, let sections = sectionLines(of: markdown) else { return nil }
        guard let hook = parseSingleBullet(sections[.hook], minimumLength: 8),
              let examples = parseExamples(sections[.examples]) else { return nil }

        var optionalValues: [Section: String] = [:]
        for section in [Section.etymology, .association, .comparison] {
            guard let lines = sections[section], lines != ["- 없음"] else { continue }
            guard let value = parseSingleBullet(lines, minimumLength: section == .comparison ? 6 : 8) else { return nil }
            optionalValues[section] = value
        }

        return ParsedMemoryAid(
            hook: hook,
            etymology: optionalValues[.etymology],
            association: optionalValues[.association],
            examples: examples,
            comparison: optionalValues[.comparison]
        )
    }

    /// Splits into known sections; nil for text outside them, an unknown or
    /// repeated heading, or headings out of order.
    private static func sectionLines(of markdown: String) -> [Section: [String]]? {
        var result: [Section: [String]] = [:]
        var remainingSections = Section.allCases[...]
        var current: Section?
        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                guard let index = remainingSections.firstIndex(where: { $0.rawValue == line }) else { return nil }
                current = remainingSections[index]
                result[remainingSections[index]] = []
                remainingSections = remainingSections[(index + 1)...]
            } else {
                guard let current else { return nil }
                result[current, default: []].append(line)
            }
        }
        return result
    }

    private static func parseSingleBullet(_ lines: [String]?, minimumLength: Int) -> String? {
        guard let lines, lines.count == 1 else { return nil }
        guard lines[0].hasPrefix("- ") else { return nil }
        let value = String(lines[0].dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isReadable(value, minimumLength: minimumLength, maxLength: 90) else { return nil }
        return value
    }

    private static func parseExamples(_ lines: [String]?) -> [Example]? {
        guard let lines, !lines.isEmpty, lines.count.isMultiple(of: 2),
              lines.count / 2 <= maximumExampleCount else { return nil }
        var examples: [Example] = []
        for index in stride(from: 0, to: lines.count, by: 2) {
            guard lines[index].hasPrefix("- EN: "), lines[index + 1].hasPrefix("- KO: ") else { return nil }
            let english = String(lines[index].dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            let korean = String(lines[index + 1].dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard isReadable(english, minimumLength: 12, maxLength: 120),
                  isReadable(korean, minimumLength: 8, maxLength: 120) else { return nil }
            examples.append(Example(english: english, korean: korean))
        }
        return examples
    }

    private static func isReadable(_ value: String, minimumLength: Int, maxLength: Int) -> Bool {
        guard value.count >= minimumLength, value.count <= maxLength else { return false }
        guard !value.contains("\n"), !value.contains("```"), !value.contains("##") else { return false }
        let lowercased = value.lowercased()
        let placeholderPatterns = [
            "...",
            "todo",
            "placeholder",
            "핵심 기억",
            "소리 연상",
            "예문 작성",
            "설명 필요"
        ]
        guard !placeholderPatterns.contains(where: lowercased.contains) else { return false }
        return true
    }

    static func contentSignature(for word: WordRecord) -> String {
        let meanings = word.activeMeanings
            .map(\.text)
            .sorted()
            .joined(separator: "|")
        return "\(word.normalizedTerm)|\(meanings)"
    }
}

/// Finds a headword or phrase in an example sentence, allowing regular
/// inflection. It catches examples written for another word; it is not a
/// morphological analyzer, so an irregular form (went) is asked for again.
enum MemoryAidHeadwordMatcher {
    /// Slots in phrase headwords such as "provide A with B", and the "be" of
    /// "be accustomed to", which a sentence writes as is, was or been.
    private static let placeholders: Set<String> = [
        "a", "b", "be", "sb", "sth", "one", "s", "oneself", "someone", "something", "somebody"
    ]

    static func contains(_ headword: String, in sentence: String) -> Bool {
        let sentenceWords = Set(words(in: sentence))
        let alternatives = headword
            .replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { "/,;".contains($0) })
            .map { words(in: String($0)).filter { !placeholders.contains($0) } }
            .filter { !$0.isEmpty }
        guard !alternatives.isEmpty else { return true }
        return alternatives.contains { required in
            required.allSatisfy { !regularForms(of: $0).isDisjoint(with: sentenceWords) }
        }
    }

    private static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
    }

    /// The base itself and every regular spelling of its inflections. Unused
    /// spellings are harmless: they are not words an example would contain.
    private static func regularForms(of base: String) -> Set<String> {
        var forms: Set<String> = [base]
        func add(_ stem: some StringProtocol, _ endings: [String]) {
            forms.formUnion(endings.map { stem + $0 })
        }
        add(base, ["s", "es", "ed", "ing", "er", "est"])
        if base.hasSuffix("e") {
            add(base, ["d", "r", "st"])
            add(base.dropLast(), ["ing"])
        }
        if base.hasSuffix("ie") { add(base.dropLast(2), ["ying"]) }
        if base.hasSuffix("y") { add(base.dropLast(), ["ies", "ied", "ier", "iest"]) }
        if base.hasSuffix("is") { add(base.dropLast(2), ["es"]) }
        if base.hasSuffix("c") { add(base, ["ked", "king"]) }
        if let last = base.last, !"aeiouwxy".contains(last) {
            add(base + String(last), ["es", "ed", "ing", "er", "est"])
        }
        return forms
    }
}

@MainActor
final class MemoryAidService {
    private let context: ModelContext
    private let session: URLSession
    private let apiKeyStore: GeminiAPIKeyStore
    private let quotaCooldownStore: GeminiQuotaCooldownStore

    init(
        context: ModelContext,
        session: URLSession = .shared,
        apiKeyStore: GeminiAPIKeyStore = .shared,
        quotaCooldownStore: GeminiQuotaCooldownStore = .shared
    ) {
        self.context = context
        self.session = session
        self.apiKeyStore = apiKeyStore
        self.quotaCooldownStore = quotaCooldownStore
    }

    func generate(
        for word: WordRecord,
        model: MemoryAidModel,
        forceRefresh: Bool = false,
        onProgress: MemoryAidProgressHandler? = nil
    ) async throws -> WordMemoryAid {
        onProgress?(.preparing)
        guard let apiKey = try apiKeyStore.load(), !apiKey.isEmpty else {
            throw MemoryAidError.missingAPIKey
        }

        do {
            let signature = MemoryAidQualityGate.contentSignature(for: word)
            let modelsToTry = [model] + model.fallbackModels
            var lastFallbackError: MemoryAidError?

            for candidateModel in modelsToTry {
                onProgress?(.checkingCache)
                if !forceRefresh, let cached = try fetchCache(wordID: word.id, model: candidateModel, signature: signature) {
                    onProgress?(.completedFromCache)
                    return WordMemoryAid(markdown: cached.markdown, generatedAt: cached.generatedAt, source: .cached, model: candidateModel)
                }

                if candidateModel != model {
                    onProgress?(.switchingModel(from: model, to: candidateModel))
                }

                onProgress?(.checkingQuota(model: candidateModel))
                if let retryAfter = quotaCooldownStore.retryAfter(for: candidateModel) {
                    onProgress?(.quotaCoolingDown(model: candidateModel, retryAfter: retryAfter))
                    lastFallbackError = .rateLimited(model: candidateModel, retryAfter: retryAfter)
                    continue
                }

                do {
                    let generatedText = try await requestValidatedMarkdown(
                        using: apiKey,
                        model: candidateModel,
                        prompts: [
                            MemoryAidPromptBuilder.build(for: word)
                        ],
                        word: word,
                        onProgress: onProgress
                    )
                    onProgress?(.saving)
                    let cache = try upsertCache(
                        wordID: word.id,
                        model: candidateModel,
                        signature: signature,
                        markdown: generatedText
                    )

                    onProgress?(.completedGenerated)
                    return WordMemoryAid(markdown: cache.markdown, generatedAt: cache.generatedAt, source: .generated, model: candidateModel)
                } catch let error as MemoryAidError {
                    if MemoryAidRequestPolicy.shouldTryFallbackModel(after: error) {
                        lastFallbackError = error
                        continue
                    }
                    throw error
                }
            }

            if let lastFallbackError {
                throw lastFallbackError
            }
            throw MemoryAidError.providerError("Gemini API 호출에 실패했습니다. 잠시 후 다시 시도하세요.")
        } catch {
            if error is MemoryAidError {
                throw error
            }
            throw MemoryAidError.providerError(MemoryAidError.userFacingMessage(for: error))
        }
    }

    /// The newest readable aid stored for the word's current meanings, whatever
    /// model or prompt version wrote it, shown until a replacement exists (#72).
    func storedAid(for word: WordRecord) throws -> WordMemoryAid? {
        let wordID = word.id
        let signature = MemoryAidQualityGate.contentSignature(for: word)
        let descriptor = FetchDescriptor<MemoryAidCacheRecord>(
            predicate: #Predicate {
                $0.wordID == wordID && $0.contentSignature == signature && $0.deletedAt == nil
            },
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        guard let cache = try context.fetch(descriptor).first(where: {
            MemoryAidQualityGate.parsed($0.markdown) != nil
        }) else { return nil }
        return WordMemoryAid(
            markdown: cache.markdown,
            generatedAt: cache.generatedAt,
            source: .cached,
            model: MemoryAidModel.resolve(storedRawValue: cache.modelRaw)
        )
    }

    private func requestValidatedMarkdown(
        using apiKey: String,
        model: MemoryAidModel,
        prompts: [String],
        word: WordRecord,
        onProgress: MemoryAidProgressHandler?
    ) async throws -> String {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: MemoryAidRequestPolicy.qualityRetryBudget)
        var lastOutput = ""
        var attempt = 0
        var promptQueue = prompts

        while attempt < MemoryAidRequestPolicy.maxQualityAttempts, let prompt = promptQueue.first {
            promptQueue.removeFirst()
            attempt += 1

            onProgress?(.requesting(attempt: attempt))
            let output = try await requestMarkdownWithRetries(
                using: apiKey,
                model: model,
                prompt: prompt,
                attempt: attempt,
                onProgress: onProgress
            )
            onProgress?(.validating(attempt: attempt))
            do throws(MemoryAidRejection) {
                return try MemoryAidQualityGate.accept(output, for: word)
            } catch {
                lastOutput = output
                guard clock.now < deadline else { break }
                onProgress?(.improvingQuality(attempt: attempt))
                promptQueue.append(MemoryAidPromptBuilder.repair(for: word, invalidOutput: output, rejection: error))
            }
        }

        if lastOutput.isEmpty {
            throw MemoryAidError.providerError("암기 도움 응답을 만들지 못했습니다. 잠시 후 다시 시도하세요.")
        }
        throw MemoryAidError.providerError("암기 도움 응답 품질이 기준을 만족하지 못했습니다. 자동 재시도 후에도 개선되지 않아 중단했습니다.")
    }

    private func requestMarkdownWithRetries(
        using apiKey: String,
        model: MemoryAidModel,
        prompt: String,
        attempt: Int,
        onProgress: MemoryAidProgressHandler?
    ) async throws -> String {
        var lastError: Error?

        let retrySchedule: [(Int, Duration)] = [(0, .zero)] + MemoryAidRequestPolicy.transientRetryDelays.enumeratedDurations()

        for (retryAttempt, delay) in retrySchedule {
            do {
                if retryAttempt > 0 {
                    onProgress?(.waitingToRetry)
                    try await Task.sleep(for: delay)
                    onProgress?(.requesting(attempt: attempt))
                }
                return try await requestMarkdown(using: apiKey, model: model, prompt: prompt)
            } catch {
                lastError = error
                if !MemoryAidRequestPolicy.shouldRetry(error: error) {
                    throw error
                }
            }
        }

        if let urlError = lastError as? URLError, urlError.code == .timedOut {
            throw MemoryAidError.requestTimedOut
        }
        if let urlError = lastError as? URLError, urlError.code == .badServerResponse {
            throw MemoryAidError.temporarilyUnavailable(model: model)
        }
        if let lastError {
            throw lastError
        }
        throw MemoryAidError.invalidResponse
    }

    private func requestMarkdown(using apiKey: String, model: MemoryAidModel, prompt: String) async throws -> String {
        let requestBody = GeminiInteractionRequest(
            model: model.rawValue,
            input: prompt,
            generationConfig: .init(
                temperature: 0.35,
                maxOutputTokens: MemoryAidRequestPolicy.maxOutputTokens
            )
        )

        let endpoint = "https://generativelanguage.googleapis.com/v1beta/interactions"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.timeoutInterval = MemoryAidRequestPolicy.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONEncoder().encode(requestBody)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw MemoryAidError.requestTimedOut
        }
        guard let http = response as? HTTPURLResponse else {
            throw MemoryAidError.invalidResponse
        }

        if !(200..<300).contains(http.statusCode) {
            if MemoryAidRequestPolicy.shouldRetryHTTPStatus(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            if let apiError = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data) {
                throw Self.providerError(
                    statusCode: http.statusCode,
                    model: model,
                    response: http,
                    quotaCooldownStore: quotaCooldownStore,
                    providerMessage: apiError.error.message
                )
            }
            throw Self.providerError(
                statusCode: http.statusCode,
                model: model,
                response: http,
                quotaCooldownStore: quotaCooldownStore,
                providerMessage: nil
            )
        }

        let decoded = try JSONDecoder().decode(GeminiInteractionResponse.self, from: data)
        guard decoded.status == "completed" else {
            throw MemoryAidError.temporarilyUnavailable(model: model)
        }
        guard let output = decoded.outputText?.trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty else {
            throw MemoryAidError.emptyResponse
        }
        return output
    }

    private static func providerError(
        statusCode: Int,
        model: MemoryAidModel,
        response: HTTPURLResponse,
        quotaCooldownStore: GeminiQuotaCooldownStore,
        providerMessage: String?
    ) -> MemoryAidError {
        if statusCode == 429 {
            let retryAfter = quotaCooldownStore.recordRateLimit(for: model, response: response)
            return .rateLimited(model: model, retryAfter: retryAfter)
        }
        if statusCode == 404 {
            return .modelUnavailable(model: model)
        }
        if statusCode == 503 {
            return .temporarilyUnavailable(model: model)
        }
        return .providerError(providerStatusMessage(statusCode: statusCode, providerMessage: providerMessage))
    }

    private static func providerStatusMessage(statusCode: Int, providerMessage: String?) -> String {
        switch statusCode {
        case 400:
            return "Gemini 요청 형식이 올바르지 않습니다. 앱을 최신 상태로 다시 설치한 뒤 재시도하세요."
        case 401, 403:
            return "Gemini API 키가 유효하지 않거나 권한이 없습니다. 설정에서 API 키를 다시 확인하세요."
        default:
            if let providerMessage, !providerMessage.isEmpty {
                return "Gemini API 호출에 실패했습니다. \(providerMessage)"
            }
            return "Gemini API 호출에 실패했습니다. 잠시 후 다시 시도하세요."
        }
    }

    private func fetchCache(wordID: UUID, model: MemoryAidModel, signature: String) throws -> MemoryAidCacheRecord? {
        let modelRaw = model.rawValue
        let promptVersion = MemoryAidPromptBuilder.version
        let descriptor = FetchDescriptor<MemoryAidCacheRecord>(
            predicate: #Predicate { cache in
                cache.wordID == wordID &&
                cache.modelRaw == modelRaw &&
                cache.promptVersion == promptVersion &&
                cache.contentSignature == signature
            }
        )
        return try context.fetch(descriptor).first
    }

    private func upsertCache(wordID: UUID, model: MemoryAidModel, signature: String, markdown: String) throws -> MemoryAidCacheRecord {
        if let existing = try fetchCache(wordID: wordID, model: model, signature: signature) {
            existing.markdown = markdown
            existing.generatedAt = .now
            try pruneObsoleteCaches(keeping: existing, wordID: wordID, model: model)
            try context.save()
            return existing
        }

        let cache = MemoryAidCacheRecord(
            wordID: wordID,
            modelRaw: model.rawValue,
            promptVersion: MemoryAidPromptBuilder.version,
            contentSignature: signature,
            markdown: markdown
        )
        context.insert(cache)
        try pruneObsoleteCaches(keeping: cache, wordID: wordID, model: model)
        try context.save()
        return cache
    }

    private func pruneObsoleteCaches(keeping current: MemoryAidCacheRecord, wordID: UUID, model: MemoryAidModel) throws {
        let modelRaw = model.rawValue
        let descriptor = FetchDescriptor<MemoryAidCacheRecord>(
            predicate: #Predicate { cache in
                cache.wordID == wordID && cache.modelRaw == modelRaw
            }
        )
        let caches = try context.fetch(descriptor)
        for cache in caches where cache.id != current.id {
            context.delete(cache)
        }
    }
}

private extension Array where Element == Duration {
    func enumeratedDurations() -> [(Int, Duration)] {
        enumerated().map { ($0.offset + 1, $0.element) }
    }
}

struct GeminiInteractionRequest: Encodable {
    struct GenerationConfig: Encodable {
        let temperature: Double
        let maxOutputTokens: Int

        enum CodingKeys: String, CodingKey {
            case temperature
            case maxOutputTokens = "max_output_tokens"
        }
    }

    let model: String
    let input: String
    let generationConfig: GenerationConfig

    enum CodingKeys: String, CodingKey {
        case model
        case input
        case generationConfig = "generation_config"
    }
}

struct GeminiInteractionResponse: Decodable {
    struct Step: Decodable {
        struct Content: Decodable {
            let type: String?
            let text: String?
        }

        let type: String?
        let content: [Content]?
    }

    let status: String?
    let steps: [Step]?

    var outputText: String? {
        guard let steps else { return nil }
        var outputParts: [String] = []
        for step in steps where step.type == "model_output" {
            for content in step.content ?? [] where content.type == nil || content.type == "text" {
                guard let text = content.text else { continue }
                outputParts.append(text)
            }
        }
        return outputParts.joined(separator: "\n")
    }
}

struct GeminiErrorEnvelope: Decodable {
    struct APIError: Decodable {
        let message: String
    }

    let error: APIError
}

final class GeminiQuotaCooldownStore {
    static let shared = GeminiQuotaCooldownStore()

    private let defaults: UserDefaults
    private let keyPrefix: String

    init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "memoryAidQuotaCooldown."
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    func retryAfter(for model: MemoryAidModel, now: Date = .now) -> Date? {
        let key = key(for: model)
        let timestamp = defaults.double(forKey: key)
        guard timestamp > 0 else { return nil }

        let retryAfter = Date(timeIntervalSince1970: timestamp)
        guard retryAfter > now else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return retryAfter
    }

    @discardableResult
    func recordRateLimit(
        for model: MemoryAidModel,
        response: HTTPURLResponse,
        now: Date = .now
    ) -> Date {
        let retryAfter = parseRetryAfter(response: response, now: now)
            ?? now.addingTimeInterval(MemoryAidRequestPolicy.defaultRateLimitCooldown)
        defaults.set(retryAfter.timeIntervalSince1970, forKey: key(for: model))
        return retryAfter
    }

    private func key(for model: MemoryAidModel) -> String {
        "\(keyPrefix)\(model.rawValue)"
    }

    private func parseRetryAfter(response: HTTPURLResponse, now: Date) -> Date? {
        guard let value = retryAfterHeaderValue(response) else { return nil }
        if let seconds = TimeInterval(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return now.addingTimeInterval(max(0, seconds))
        }
        return Self.retryAfterDateFormatter.date(from: value)
    }

    private func retryAfterHeaderValue(_ response: HTTPURLResponse) -> String? {
        for (key, value) in response.allHeaderFields {
            guard
                let header = key as? String,
                header.caseInsensitiveCompare("Retry-After") == .orderedSame
            else {
                continue
            }
            return String(describing: value)
        }
        return nil
    }

    private static let retryAfterDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter
    }()
}

final class GeminiAPIKeyStore {
    static let shared = GeminiAPIKeyStore()

    private let service: String
    private let account = "api-key"

    /// The key lives only in this device's Keychain; tests pass their own
    /// service so they never read or write the user's key.
    init(service: String = "com.swainyun.Vocab.gemini") {
        self.service = service
    }

    func load() throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainStoreError.unhandled(status)
        }
    }

    func save(_ value: String) throws {
        let data = Data(value.utf8)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unhandled(addStatus)
            }
            return
        }

        guard updateStatus == errSecSuccess else {
            throw KeychainStoreError.unhandled(updateStatus)
        }
    }

    func delete() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unhandled(status)
        }
    }
}

enum KeychainStoreError: LocalizedError {
    case unhandled(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unhandled(let status):
            "키체인 저장소 처리에 실패했습니다. (OSStatus \(status))"
        }
    }
}
