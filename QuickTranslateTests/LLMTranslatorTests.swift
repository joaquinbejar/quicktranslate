@testable import QuickTranslate
import XCTest

/// Tests for LLMTranslator using URLProtocol mocking.
final class LLMTranslatorTests: XCTestCase {
    private let suiteName = "com.quicktranslate.tests.llm"
    private var vault: KeychainVault!
    private var defaults: UserDefaults!
    private var session: URLSession!

    override func setUpWithError() throws {
        try super.setUpWithError()
        vault = KeychainVault(serviceIdentifier: "com.quicktranslate.test-llm")
        try vault.save(apiKey: "secret-key")
        defaults = UserDefaults(suiteName: suiteName)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        session = URLSession(configuration: config)
    }

    override func tearDown() {
        try? vault.delete()
        defaults.removePersistentDomain(forName: suiteName)
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    /// Translates `source` with every request answered by `json`.
    private func translate(
        _ provider: TranslationProvider,
        json: String,
        status: Int = 200,
        source: String = "Hello",
        onRequest: ((URLRequest) -> Void)? = nil
    ) async throws -> String {
        MockURLProtocol.requestHandler = { request in
            onRequest?(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (response, Data(json.utf8))
        }
        let translator = LLMTranslator(
            provider: provider,
            model: provider.defaultModel,
            keychainVault: vault,
            preferences: UserPreferences(defaults: defaults),
            session: session
        )
        return try await translator.translate(
            TranslationRequest(sourceText: source, targetLanguage: .spanish)
        ).translatedText
    }

    private func assertFails(
        _ provider: TranslationProvider,
        json: String,
        status: Int = 200,
        line: UInt = #line,
        where matches: (TranslationError) -> Bool
    ) async {
        do {
            let text = try await translate(provider, json: json, status: status)
            XCTFail("Expected an error, got \"\(text)\"", line: line)
        } catch let error as TranslationError {
            XCTAssertTrue(matches(error), "Unexpected error: \(error)", line: line)
        } catch {
            XCTFail("Unexpected error type: \(error)", line: line)
        }
    }

    func testParsesEveryProvider() async throws {
        let answers: [(TranslationProvider, String)] = [
            (.openai, #"{"choices":[{"finish_reason":"stop","message":{"content":"Hola"}}]}"#),
            (.gemini, #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"Hola"}]}}]}"#),
            (.claude, #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Hola"}]}"#),
            (.ollama, #"{"done_reason":"stop","message":{"content":"<think>x</think>\nHola"}}"#),
        ]
        for (provider, json) in answers {
            let text = try await translate(provider, json: json)
            XCTAssertEqual(text, "Hola", provider.displayName)
        }
    }

    func testTruncatedAnswersAreErrors() async {
        let answers: [(TranslationProvider, String)] = [
            (.openai, #"{"choices":[{"finish_reason":"length","message":{"content":"Ho"}}]}"#),
            (.gemini, #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{}}]}"#),
            (.claude, #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"Ho"}]}"#),
            (.ollama, #"{"done_reason":"length","message":{"content":"Ho"}}"#),
        ]
        for (provider, json) in answers {
            await assertFails(provider, json: json) { if case .truncatedResponse = $0 { return true } else { return false } }
        }
    }

    func testFilteredAnswersAreErrors() async {
        let answers: [(TranslationProvider, String)] = [
            (.openai, #"{"choices":[{"finish_reason":"content_filter","message":{"content":"Ho"}}]}"#),
            (.gemini, #"{"candidates":[{"finishReason":"RECITATION","content":{"parts":[{"text":"Ho"}]}}]}"#),
        ]
        for (provider, json) in answers {
            await assertFails(provider, json: json) { if case .stoppedEarly = $0 { return true } else { return false } }
        }
    }

    func testTextTooLongForOllamaIsRejected() async {
        do {
            _ = try await translate(.ollama, json: "{}", source: String(repeating: "a", count: 70000))
            XCTFail("Expected an error")
        } catch TranslationError.textTooLong {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testEmptyAnswersAreErrors() async {
        let answers: [(TranslationProvider, String)] = [
            (.openai, #"{"choices":[{"finish_reason":"stop","message":{"content":" \n"}}]}"#),
            (.gemini, #"{"candidates":[{"finishReason":"STOP"}]}"#),
            (.claude, #"{"stop_reason":"end_turn","content":[]}"#),
            (.ollama, #"{"done_reason":"stop","message":{"content":"<think>abc</think>"}}"#),
        ]
        for (provider, json) in answers {
            await assertFails(provider, json: json) { if case .invalidResponse = $0 { return true } else { return false } }
        }
    }

    func testGeminiJoinsPartsAndSkipsThoughts() async throws {
        let json = #"{"candidates":[{"content":{"parts":[{"text":"hmm","thought":true},{"text":"uno "},{"text":"dos"}]}}]}"#
        let text = try await translate(.gemini, json: json)
        XCTAssertEqual(text, "uno dos")
    }

    func testGeminiKeyIsNotInTheURL() async throws {
        var captured: URLRequest?
        let json = #"{"candidates":[{"content":{"parts":[{"text":"Hola"}]}}]}"#
        _ = try await translate(.gemini, json: json, onRequest: { captured = $0 })
        XCTAssertFalse(try XCTUnwrap(captured?.url).absoluteString.contains("secret-key"))
        XCTAssertEqual(captured?.value(forHTTPHeaderField: "x-goog-api-key"), "secret-key")
    }

    func testKeyUnderTestIsUsedWithoutSavingIt() async throws {
        var sentKey: String?
        MockURLProtocol.requestHandler = { request in
            sentKey = request.value(forHTTPHeaderField: "x-api-key")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"content":[{"type":"text","text":"Hola"}]}"#.utf8))
        }
        let translator = LLMTranslator(
            provider: .claude, model: "m", keychainVault: vault,
            preferences: UserPreferences(defaults: defaults), apiKey: "typed-key", session: session
        )
        _ = try await translator.translate(TranslationRequest(sourceText: "Hello", targetLanguage: .spanish))
        XCTAssertEqual(sentKey, "typed-key")
        XCTAssertEqual(try vault.retrieve(), "secret-key")
    }

    func testOuterWhitespaceIsPreserved() async throws {
        let json = #"{"choices":[{"message":{"content":"Hola"}}]}"#
        let text = try await translate(.openai, json: json, source: "  Hello\n\n")
        XCTAssertEqual(text, "  Hola\n\n")
        XCTAssertEqual(LLMTranslator.restoringOuterWhitespace(of: "a", in: "b"), "b")
    }

    func testErrorMapping() async {
        await assertFails(.openai, json: #"{"error":{"code":"insufficient_quota","message":"x"}}"#, status: 429) {
            if case .quotaExceeded = $0 { return true } else { return false }
        }
        await assertFails(.openai, json: #"{"error":{"message":"slow down"}}"#, status: 429) {
            if case .rateLimited("slow down") = $0 { return true } else { return false }
        }
        await assertFails(.ollama, json: #"{"error":"proxy login needed"}"#, status: 401) {
            if case .apiError(401, "proxy login needed") = $0 { return true } else { return false }
        }
        await assertFails(.claude, json: #"{"error":{"message":"bad key"}}"#, status: 401) {
            if case .invalidApiKey("bad key") = $0 { return true } else { return false }
        }
        await assertFails(.claude, json: #"{"error":{"message":"Overloaded"}}"#, status: 529) {
            if case .apiError(529, "Overloaded") = $0 { return true } else { return false }
        }
    }

    func testUnreachableOllamaFailsBeforeTheChatRequest() async {
        var paths: [String] = []
        MockURLProtocol.requestHandler = { request in
            paths.append(request.url!.path)
            throw URLError(.cannotConnectToHost)
        }
        let translator = LLMTranslator(
            provider: .ollama, model: "m", keychainVault: vault,
            preferences: UserPreferences(defaults: defaults), session: session
        )
        do {
            _ = try await translator.translate(TranslationRequest(sourceText: "Hello", targetLanguage: .spanish))
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.hasPrefix("Could not connect"), error.localizedDescription)
        }
        XCTAssertEqual(paths, ["/api/version"])
    }
}
