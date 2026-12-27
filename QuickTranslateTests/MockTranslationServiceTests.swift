@testable import QuickTranslate
import XCTest

/// Tests to verify MockTranslationService behaves correctly for use in other tests.
final class MockTranslationServiceTests: XCTestCase {
    func testDefaultReturnsMockTranslation() async throws {
        let mock = MockTranslationService()
        let request = TranslationRequest(sourceText: "Hello", targetLanguage: .spanish)
        let result = try await mock.translate(request)

        XCTAssertEqual(result.translatedText, "mock translation")
        XCTAssertTrue(mock.translateCalled)
        XCTAssertEqual(mock.translateCallCount, 1)
        XCTAssertEqual(mock.lastRequest?.sourceText, "Hello")
        XCTAssertEqual(mock.lastRequest?.targetLanguage, .spanish)
    }

    func testConfiguredResult() async throws {
        let mock = MockTranslationService()
        mock.resultToReturn = TranslationResult(translatedText: "Hola", detectedSourceLanguage: "EN")

        let request = TranslationRequest(sourceText: "Hello", targetLanguage: .spanish)
        let result = try await mock.translate(request)

        XCTAssertEqual(result.translatedText, "Hola")
    }

    func testConfiguredError() async {
        let mock = MockTranslationService()
        mock.errorToThrow = TranslationError.rateLimited()

        let request = TranslationRequest(sourceText: "Hello", targetLanguage: .spanish)

        do {
            _ = try await mock.translate(request)
            XCTFail("Expected error")
        } catch let error as TranslationError {
            if case .rateLimited = error {
                // Expected
            } else {
                XCTFail("Expected .rateLimited")
            }
        } catch {
            XCTFail("Unexpected error type")
        }
    }

    func testReset() async throws {
        let mock = MockTranslationService()
        let request = TranslationRequest(sourceText: "Hello", targetLanguage: .english)
        _ = try await mock.translate(request)

        mock.reset()

        XCTAssertFalse(mock.translateCalled)
        XCTAssertEqual(mock.translateCallCount, 0)
        XCTAssertNil(mock.lastRequest)
    }

    func testMultipleCalls() async throws {
        let mock = MockTranslationService()
        let r1 = TranslationRequest(sourceText: "A", targetLanguage: .english)
        let r2 = TranslationRequest(sourceText: "B", targetLanguage: .spanish)

        _ = try await mock.translate(r1)
        _ = try await mock.translate(r2)

        XCTAssertEqual(mock.translateCallCount, 2)
        XCTAssertEqual(mock.lastRequest?.sourceText, "B")
    }

    func testFallbackUsesBackupWhenDefaultFails() async throws {
        let primary = MockTranslationService()
        primary.errorToThrow = TranslationError.rateLimited()
        let backup = MockTranslationService()
        backup.resultToReturn = TranslationResult(translatedText: "Hola", detectedSourceLanguage: nil)

        let chain = FallbackTranslator(candidates: [
            .init(label: "primary", service: primary),
            .init(label: "backup", service: backup),
        ])
        let result = try await chain.translate(TranslationRequest(sourceText: "Hello", targetLanguage: .spanish))

        XCTAssertEqual(result.translatedText, "Hola")
        XCTAssertEqual(primary.translateCallCount, 1)
        XCTAssertEqual(backup.translateCallCount, 1)
    }

    func testFallbackSkipsBackupsWhenDefaultSucceeds() async throws {
        let primary = MockTranslationService()
        let backup = MockTranslationService()

        let chain = FallbackTranslator(candidates: [
            .init(label: "primary", service: primary),
            .init(label: "backup", service: backup),
        ])
        _ = try await chain.translate(TranslationRequest(sourceText: "Hello", targetLanguage: .spanish))

        XCTAssertFalse(backup.translateCalled)
    }

    func testFallbackReportsEveryFailure() async {
        let primary = MockTranslationService()
        primary.errorToThrow = TranslationError.rateLimited()
        let backup = MockTranslationService()
        backup.errorToThrow = TranslationError.noApiKey

        let chain = FallbackTranslator(candidates: [
            .init(label: "primary", service: primary),
            .init(label: "backup", service: backup),
        ])
        do {
            _ = try await chain.translate(TranslationRequest(sourceText: "Hello", targetLanguage: .spanish))
            XCTFail("Expected error")
        } catch TranslationError.allProvidersFailed(let summary) {
            XCTAssertTrue(summary.contains("primary"))
            XCTAssertTrue(summary.contains("backup"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

