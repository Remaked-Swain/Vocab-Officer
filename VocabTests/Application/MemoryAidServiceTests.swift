import SwiftData
import XCTest
@testable import Vocab

final class MemoryAidServiceTests: XCTestCase {
    func testInteractionResponseConcatenatesModelOutputTextParts() throws {
        let response = try JSONDecoder().decode(
            GeminiInteractionResponse.self,
            from: Data(
                """
                {
                  "status": "completed",
                  "steps": [
                    {
                      "type": "model_output",
                      "content": [
                        { "type": "text", "text": "## 한줄 기억\\n핵심" },
                        { "type": "text", "text": "## 예문\\nExample" }
                      ]
                    }
                  ]
                }
                """.utf8
            )
        )

        XCTAssertEqual(response.outputText, "## 한줄 기억\n핵심\n## 예문\nExample")
        XCTAssertEqual(response.status, "completed")
    }

    func testInteractionResponsePreservesIncompleteStatus() throws {
        let response = try JSONDecoder().decode(
            GeminiInteractionResponse.self,
            from: Data(
                """
                {
                  "status": "incomplete",
                  "steps": [
                    {
                      "type": "model_output",
                      "content": [
                        { "type": "text", "text": "partial" }
                      ]
                    }
                  ]
                }
                """.utf8
            )
        )

        XCTAssertEqual(response.status, "incomplete")
        XCTAssertEqual(response.outputText, "partial")
    }

    func testInteractionRequestUsesCurrentAPIShape() throws {
        let request = GeminiInteractionRequest(
            model: MemoryAidModel.gemini35FlashLite.rawValue,
            input: "prompt",
            generationConfig: .init(temperature: 0.35, maxOutputTokens: MemoryAidRequestPolicy.maxOutputTokens)
        )

        let json = String(data: try JSONEncoder().encode(request), encoding: .utf8) ?? ""

        XCTAssertTrue(json.contains("\"model\":\"gemini-3.5-flash-lite\""))
        XCTAssertTrue(json.contains("\"input\":\"prompt\""))
        XCTAssertTrue(json.contains("\"generation_config\""))
        XCTAssertTrue(json.contains("\"max_output_tokens\":850"))
        XCTAssertFalse(json.contains("\"contents\""))
    }

    func testDefaultModelUsesCurrentLowQuotaModelAndFallbacks() {
        XCTAssertEqual(MemoryAidModel.defaultModel, .gemini35FlashLite)
        XCTAssertEqual(MemoryAidModel.gemini38Flash.fallbackModels, [.gemini35FlashLite, .gemini31FlashLite])
        XCTAssertEqual(MemoryAidModel.gemini35FlashLite.fallbackModels, [.gemini31FlashLite])
        XCTAssertEqual(MemoryAidModel.gemini31FlashLite.fallbackModels, [.gemini35FlashLite])
    }

    func testLegacyModelSelectionMigratesToCurrentQualityModel() {
        XCTAssertEqual(MemoryAidModel.resolve(storedRawValue: "gemini-3.5-flash"), .gemini38Flash)
        XCTAssertEqual(MemoryAidModel.resolve(storedRawValue: "unknown-model"), .defaultModel)
    }

    func testPromptBuilderIncludesHeadwordAndMeanings() {
        let word = WordRecord(term: "derive")
        let meaning = MeaningRecord(text: "끌어내다")
        meaning.word = word
        word.appendMeaning(meaning)

        let prompt = MemoryAidPromptBuilder.build(for: word)

        XCTAssertEqual(MemoryAidPromptBuilder.version, 5)
        XCTAssertTrue(prompt.contains("Word: derive"))
        XCTAssertTrue(prompt.contains("Meanings: 끌어내다"))
        XCTAssertTrue(prompt.contains("## 한줄 기억"))
        XCTAssertTrue(prompt.contains("## 비교"))
        XCTAssertTrue(prompt.contains("must contain the word itself"))
    }

    func testRepairPromptStatesWhyTheAnswerWasRejectedAndRepeatsTheRules() {
        let prompt = MemoryAidPromptBuilder.repair(
            for: WordRecord(term: "derive"),
            invalidOutput: "bad answer",
            rejection: .exampleMissesHeadword
        )

        XCTAssertTrue(prompt.contains(MemoryAidRejection.exampleMissesHeadword.instruction))
        XCTAssertTrue(prompt.contains("bad answer"))
        XCTAssertTrue(prompt.contains("must contain the word itself"))
    }

    func testQualityGateAcceptsOneStrategyAndOneExamplePerMeaning() throws {
        let markdown = """
        ## 한줄 기억
        - 흩어진 재료를 한데 모아 틀을 세우는 그림

        ## 형태/어원
        - con(함께) + struct(쌓다) → 함께 쌓아 올리다

        ## 예문
        - EN: They constructed a bridge last year.
        - KO: 그들은 작년에 다리를 건설했다.
        - EN: She is constructing a new theory.
        - KO: 그녀는 새로운 이론을 구성하고 있다.
        """

        XCTAssertEqual(try MemoryAidQualityGate.accept(markdown, for: WordRecord(term: "construct")), markdown)
    }

    func testQualityGateAcceptsAnAidWithoutAStrategyButNotWithBoth() throws {
        let word = WordRecord(term: "derive")
        let withoutStrategy = """
        ## 한줄 기억
        - 근원에서 결과를 끌어내는 그림

        ## 예문
        - EN: I derive energy from study.
        - KO: 나는 공부에서 힘을 얻는다.
        """

        XCTAssertEqual(try MemoryAidQualityGate.accept(withoutStrategy, for: word), withoutStrategy)
        XCTAssertThrowsError(try MemoryAidQualityGate.accept(Self.fiveSectionAid, for: word)) {
            XCTAssertEqual($0 as? MemoryAidRejection, .strategyCount)
        }
    }

    func testQualityGateRequiresAnAssociationToLeadFromACueToTheMeaning() throws {
        let word = WordRecord(term: "foe")
        func aid(association: String) -> String {
            """
            ## 한줄 기억
            - friend의 정반대편에 서 있는 사람이니 적

            ## 연상 포인트
            - \(association)

            ## 예문
            - EN: The two nations were once foes.
            - KO: 두 나라는 한때 적이었다.
            """
        }
        let withCue = aid(association: "friend or foe(아군이냐 적이냐) → 친구의 반대말, 적")

        XCTAssertEqual(try MemoryAidQualityGate.accept(withCue, for: word), withCue)
        for association in ["친구와 적이 마주 보고 선 전쟁터", "→ 친구의 반대말인 적", "friend or foe →"] {
            XCTAssertThrowsError(try MemoryAidQualityGate.accept(aid(association: association), for: word), association) {
                XCTAssertEqual($0 as? MemoryAidRejection, .associationMissesCue)
            }
        }
    }

    func testQualityGateRejectsExampleWithoutTheHeadword() {
        let markdown = """
        ## 한줄 기억
        - 근원에서 결과를 끌어내는 그림

        ## 예문
        - EN: I get energy from study.
        - KO: 나는 공부에서 힘을 얻는다.
        """

        XCTAssertThrowsError(try MemoryAidQualityGate.accept(markdown, for: WordRecord(term: "derive"))) {
            XCTAssertEqual($0 as? MemoryAidRejection, .exampleMissesHeadword)
        }
    }

    func testHeadwordMatcherAllowsRegularFormsAndPhraseSlots() {
        let accepted = [
            ("study", "He studies every night."),
            ("run", "She is running late."),
            ("make", "They are making progress."),
            ("try", "He tries hard."),
            ("try", "She tried again."),
            ("use", "They are using water."),
            ("owe", "He left owing money."),
            ("die", "The plant is dying."),
            ("go through", "She is going through a hard time."),
            ("do without", "He does without sugar."),
            ("panic", "The crowd panicked."),
            ("easy", "This is the easiest way."),
            ("be accustomed to", "She is accustomed to noise."),
            ("analysis", "Both analyses agree."),
            ("provide A with B", "The city provides residents with water."),
            ("instead of O", "She drank tea instead of coffee."),
            ("take ~ for granted", "We took nothing; never take water for granted."),
            ("derive (from)", "The word derives its force here."),
            ("grey/gray", "The sky turned gray."),
            ("cliché", "That line is a cliche.")
        ]
        for (headword, sentence) in accepted {
            XCTAssertTrue(MemoryAidHeadwordMatcher.contains(headword, in: sentence), headword)
        }
        let rejected = [
            ("derive", "I get energy from study."),
            ("cat", "This category is new."),
            ("take off", "Please take your seat."),
            ("content", "The contest ended early."),
            ("principle", "The principal spoke first."),
            ("ox", "The oxygen ran out.")
        ]
        for (headword, sentence) in rejected {
            XCTAssertFalse(MemoryAidHeadwordMatcher.contains(headword, in: sentence), headword)
        }
    }

    func testStoredFiveSectionAidStaysReadable() throws {
        let aid = try XCTUnwrap(MemoryAidQualityGate.parsed(Self.fiveSectionAid))

        XCTAssertNotNil(aid.etymology)
        XCTAssertNotNil(aid.association)
        XCTAssertEqual(aid.examples.count, 1)
        XCTAssertNil(aid.comparison, "없음 is not worth a section")
    }

    @MainActor
    func testStoredAidReturnsTheNewestReadableAidOfCurrentMeaningsFromAnyVersion() throws {
        let context = ModelContext(try VocabModelContainerFactory.makeInMemoryContainer())
        let word = WordRecord(term: "derive")
        context.insert(word)
        let signature = MemoryAidQualityGate.contentSignature(for: word)
        func insertAid(signature: String, markdown: String, age: TimeInterval) {
            context.insert(MemoryAidCacheRecord(
                wordID: word.id, modelRaw: MemoryAidModel.gemini38Flash.rawValue, promptVersion: 4,
                contentSignature: signature, markdown: markdown, generatedAt: .now.addingTimeInterval(-age)
            ))
        }
        let service = MemoryAidService(context: context)
        XCTAssertNil(try service.storedAid(for: word))

        insertAid(signature: signature, markdown: Self.fiveSectionAid, age: 300)
        insertAid(signature: signature, markdown: "unreadable", age: 200)
        insertAid(signature: "other meanings", markdown: Self.fiveSectionAid, age: 100)

        let stored = try XCTUnwrap(try service.storedAid(for: word))
        XCTAssertEqual(stored.markdown, Self.fiveSectionAid)
        XCTAssertEqual(stored.generatedAt.timeIntervalSinceNow, -300, accuracy: 5)
        XCTAssertEqual(stored.authorName, MemoryAidModel.gemini38Flash.displayName)
    }

    /// Written under prompt version 4, which always filled five sections.
    private static let fiveSectionAid = """
        ## 한줄 기억
        - derive는 안에서 밖으로 뜻을 끌어내는 느낌

        ## 형태/어원
        - de-와 rive 연결은 불확실하므로 의미 중심으로 기억

        ## 연상 포인트
        - 드라이브에서 방향을 끌어내듯 원천에서 얻는 장면

        ## 예문
        - EN: I derive energy from study.
        - KO: 공부에서 힘을 얻는다.

        ## 비교
        - 없음
        """

    func testQualityGateRejectsMissingSections() {
        XCTAssertNil(MemoryAidQualityGate.parsed("## 한줄 기억\n하나만 있음"))
    }

    func testQualityGateRejectsUnknownRepeatedOrMisorderedHeadings() {
        let hook = "## 한줄 기억\n- 근원에서 결과를 끌어내는 그림"
        let example = "## 예문\n- EN: I derive energy from study.\n- KO: 나는 공부에서 힘을 얻는다."

        XCTAssertNotNil(MemoryAidQualityGate.parsed("\(hook)\n\n\(example)"))
        XCTAssertNil(MemoryAidQualityGate.parsed("\(example)\n\n\(hook)"))
        XCTAssertNil(MemoryAidQualityGate.parsed("\(hook)\n\n\(hook)\n\n\(example)"))
        XCTAssertNil(MemoryAidQualityGate.parsed("\(hook)\n\n## 기타\n- 알 수 없는 구역\n\n\(example)"))
        XCTAssertNil(MemoryAidQualityGate.parsed("설명입니다\n\n\(hook)\n\n\(example)"))
    }

    func testQualityGateRejectsUnreadableStructure() {
        let markdown = """
        ## 한줄 기억
        - 핵심 기억
        - 줄이 두 개

        ## 형태/어원
        - derive는 ...

        ## 연상 포인트
        - 소리 연상

        ## 예문
        - EN: I derive energy from study.
        - KO: 공부에서 힘을 얻는다.

        ## 비교
        - drive와 헷갈리지 말기
        """

        XCTAssertNil(MemoryAidQualityGate.parsed(markdown))
    }

    func testQualityGateRejectsPlaceholderContent() {
        let markdown = """
        ## 한줄 기억
        - 핵심 기억

        ## 형태/어원
        - 설명 필요

        ## 연상 포인트
        - 소리 연상

        ## 예문
        - EN: Example sentence here.
        - KO: 예문 작성 필요

        ## 비교
        - ...
        """

        XCTAssertNil(MemoryAidQualityGate.parsed(markdown))
    }

    func testQualityGateRejectsOverlyShortContent() {
        let markdown = """
        ## 한줄 기억
        - 짧음

        ## 형태/어원
        - 짧다

        ## 연상 포인트
        - 짧다

        ## 예문
        - EN: Too short.
        - KO: 짧다

        ## 비교
        - 없음
        """

        XCTAssertNil(MemoryAidQualityGate.parsed(markdown))
    }

    func testQualityGateNormalizesValidOutput() {
        let markdown = """
        ## 한줄 기억
          - derive는 근원에서 결과를 끌어내는 동사

        ## 형태/어원
         - 어원 설명은 불확실하니 from과 함께 의미를 고정

        ## 연상 포인트
        - 자료에서 결론을 끌어내는 시험 지문 장면

        ## 예문
        - EN: I derive energy from study.
        - KO: 공부에서 힘을 얻는다.

        ## 비교
        - drive와 헷갈리지 말기
        """

        let normalized = MemoryAidQualityGate.parsed(markdown)?.normalizedMarkdown

        XCTAssertEqual(
            normalized,
            """
            ## 한줄 기억
            - derive는 근원에서 결과를 끌어내는 동사

            ## 형태/어원
            - 어원 설명은 불확실하니 from과 함께 의미를 고정

            ## 연상 포인트
            - 자료에서 결론을 끌어내는 시험 지문 장면

            ## 예문
            - EN: I derive energy from study.
            - KO: 공부에서 힘을 얻는다.

            ## 비교
            - drive와 헷갈리지 말기
            """
        )
    }

    func testRequestPolicyRetriesTransientHTTPStatus() {
        XCTAssertTrue(MemoryAidRequestPolicy.shouldRetryHTTPStatus(408))
        XCTAssertTrue(MemoryAidRequestPolicy.shouldRetryHTTPStatus(500))
        XCTAssertFalse(MemoryAidRequestPolicy.shouldRetryHTTPStatus(503))
        XCTAssertFalse(MemoryAidRequestPolicy.shouldRetryHTTPStatus(400))
        XCTAssertFalse(MemoryAidRequestPolicy.shouldRetryHTTPStatus(429))
    }

    func testRequestPolicyCapsQualityRetriesAndOutputSize() {
        XCTAssertEqual(MemoryAidRequestPolicy.maxQualityAttempts, 3)
        XCTAssertGreaterThanOrEqual(MemoryAidRequestPolicy.maxOutputTokens, 750)
        XCTAssertLessThanOrEqual(MemoryAidRequestPolicy.maxOutputTokens, 900)
        XCTAssertEqual(MemoryAidRequestPolicy.defaultRateLimitCooldown, 90)
    }

    func testRequestPolicyRetriesTimeoutAndTransientNetworkErrors() {
        XCTAssertTrue(MemoryAidRequestPolicy.shouldRetry(error: URLError(.timedOut)))
        XCTAssertTrue(MemoryAidRequestPolicy.shouldRetry(error: URLError(.badServerResponse)))
        XCTAssertTrue(MemoryAidRequestPolicy.shouldRetry(error: MemoryAidError.requestTimedOut))
        XCTAssertFalse(MemoryAidRequestPolicy.shouldRetry(error: URLError(.userAuthenticationRequired)))
    }

    func testUserFacingMessageMapsSystemErrorsToNaturalLanguage() {
        XCTAssertEqual(
            MemoryAidError.userFacingMessage(for: URLError(.timedOut)),
            "Gemini 응답 대기 시간이 길어 요청을 중단했습니다. 잠시 후 다시 시도하세요."
        )
        XCTAssertEqual(
            MemoryAidError.userFacingMessage(for: URLError(.notConnectedToInternet)),
            "네트워크 연결이 불안정합니다. 인터넷 상태를 확인한 뒤 다시 시도하세요."
        )
        XCTAssertEqual(
            MemoryAidError.userFacingMessage(for: URLError(.badServerResponse)),
            "Gemini 서버 응답이 일시적으로 불안정합니다. 잠시 후 다시 시도하세요."
        )
    }

    func testRateLimitErrorMentionsModelAndLighterModel() {
        let message = MemoryAidError.userFacingMessage(
            for: MemoryAidError.rateLimited(model: .gemini38Flash, retryAfter: nil)
        )

        XCTAssertTrue(message.contains("Gemini 3.8 Flash"))
        XCTAssertTrue(message.contains("가벼운 모델"))
    }

    func testFallbackPolicyAcceptsModelSpecificProviderFailuresOnly() {
        XCTAssertTrue(
            MemoryAidRequestPolicy.shouldTryFallbackModel(
                after: MemoryAidError.rateLimited(model: .gemini38Flash, retryAfter: nil)
            )
        )
        XCTAssertTrue(
            MemoryAidRequestPolicy.shouldTryFallbackModel(
                after: MemoryAidError.modelUnavailable(model: .gemini35FlashLite)
            )
        )
        XCTAssertTrue(
            MemoryAidRequestPolicy.shouldTryFallbackModel(
                after: MemoryAidError.temporarilyUnavailable(model: .gemini31FlashLite)
            )
        )
        XCTAssertTrue(
            MemoryAidRequestPolicy.shouldTryFallbackModel(
                after: MemoryAidError.requestTimedOut
            )
        )
        XCTAssertFalse(MemoryAidRequestPolicy.shouldTryFallbackModel(after: URLError(.notConnectedToInternet)))
    }

    func testRateLimitCooldownStoreUsesRetryAfterSeconds() {
        let defaults = UserDefaults(suiteName: "VocabTests.\(UUID().uuidString)")!
        let store = GeminiQuotaCooldownStore(defaults: defaults, keyPrefix: "testQuota.")
        let now = Date(timeIntervalSince1970: 1_000)
        let response = HTTPURLResponse(
            url: URL(string: "https://generativelanguage.googleapis.com")!,
            statusCode: 429,
            httpVersion: nil,
            headerFields: ["Retry-After": "120"]
        )!

        let retryAfter = store.recordRateLimit(for: .gemini38Flash, response: response, now: now)

        XCTAssertEqual(retryAfter.timeIntervalSince(now), 120, accuracy: 0.001)
        XCTAssertEqual(store.retryAfter(for: .gemini38Flash, now: now.addingTimeInterval(60)), retryAfter)
        XCTAssertNil(store.retryAfter(for: .gemini38Flash, now: now.addingTimeInterval(121)))
    }

    func testRateLimitCooldownStoreFallsBackWhenRetryAfterHeaderIsMissing() {
        let defaults = UserDefaults(suiteName: "VocabTests.\(UUID().uuidString)")!
        let store = GeminiQuotaCooldownStore(defaults: defaults, keyPrefix: "testQuota.")
        let now = Date(timeIntervalSince1970: 1_000)
        let response = HTTPURLResponse(
            url: URL(string: "https://generativelanguage.googleapis.com")!,
            statusCode: 429,
            httpVersion: nil,
            headerFields: [:]
        )!

        let retryAfter = store.recordRateLimit(for: .gemini31FlashLite, response: response, now: now)

        XCTAssertEqual(retryAfter.timeIntervalSince(now), MemoryAidRequestPolicy.defaultRateLimitCooldown, accuracy: 0.001)
        XCTAssertEqual(store.retryAfter(for: .gemini31FlashLite, now: now), retryAfter)
    }

    func testProgressStageProvidesUserReadableStatus() {
        XCTAssertEqual(MemoryAidProgressStage.preparing.title, "요청 준비 중")
        XCTAssertEqual(MemoryAidProgressStage.checkingQuota(model: .gemini31FlashLite).title, "API 호출 가능 여부 확인 중")
        XCTAssertEqual(MemoryAidProgressStage.requesting(attempt: 1).detail, "단어와 뜻을 바탕으로 암기 도움을 요청합니다.")
        XCTAssertEqual(MemoryAidProgressStage.requesting(attempt: 2).detail, "2번째 요청을 보내고 있습니다.")
        XCTAssertEqual(MemoryAidProgressStage.validating(attempt: 2).detail, "2번째 응답의 품질을 검사합니다.")
        XCTAssertFalse(MemoryAidProgressStage.quotaCoolingDown(model: .gemini31FlashLite, retryAfter: .now).detail.isEmpty)
        XCTAssertFalse(MemoryAidProgressStage.waitingToRetry.detail.isEmpty)
    }
}
