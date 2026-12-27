@testable import QuickTranslate
import XCTest

/// Tests for UserPreferences.
final class UserPreferencesTests: XCTestCase {
    private var defaults: UserDefaults!
    /// One fixed suite: a random name per test leaves a file behind in ~/Library/Preferences.
    private let suiteName = "com.quicktranslate.tests.preferences"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testDefaultProvider() {
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedProvider, .openai)
    }

    func testDefaultModel() {
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedModel, TranslationProvider.openai.defaultModel)
    }

    func testDefaultSystemPrompt() {
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.systemPrompt, UserPreferences.defaultSystemPrompt)
    }

    func testProviderPersistence() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedProvider = .claude

        let prefs2 = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.selectedProvider, .claude)
    }

    func testModelPersistence() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedProvider = .openai
        prefs.selectedModel = "gpt-4o"

        let prefs2 = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.selectedModel, "gpt-4o")
    }

    func testSystemPromptPersistence() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.systemPrompt = "Custom prompt"

        let prefs2 = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.systemPrompt, "Custom prompt")
    }

    func testSwitchingProviderResetsModelIfInvalid() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedProvider = .openai
        prefs.selectedModel = "gpt-4o"

        prefs.selectedProvider = .claude
        XCTAssertTrue(TranslationProvider.claude.models.contains(prefs.selectedModel))
    }

    func testResolvedPrompt() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.systemPrompt = "Translate to {target_language} please."

        let resolved = prefs.resolvedPrompt(for: "Spanish")
        XCTAssertEqual(resolved, "Translate to Spanish please.")
    }

    func testResetPromptToDefault() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.systemPrompt = "Custom"
        XCTAssertNotEqual(prefs.systemPrompt, UserPreferences.defaultSystemPrompt)

        prefs.resetPromptToDefault()
        XCTAssertEqual(prefs.systemPrompt, UserPreferences.defaultSystemPrompt)
    }

    func testInvalidProviderFallsBackToOpenAI() {
        defaults.set("nonexistent", forKey: "selectedProvider")
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedProvider, .openai)
    }

    func testInvalidModelFallsBackToProviderDefault() {
        defaults.set("claude", forKey: "selectedProvider")
        defaults.set("nonexistent-model", forKey: "selectedModel")
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedModel, TranslationProvider.claude.defaultModel)
    }

    func testRetiredClaudeModelMigratesToCurrentDefault() {
        defaults.set("claude", forKey: "selectedProvider")
        defaults.set("claude-sonnet-4-20250514", forKey: "selectedModel")
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedModel, "claude-opus-5-6")
    }

    func testModelsArePerProvider() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.setModel("gpt-4o", for: .openai)
        prefs.setModel("claude-haiku-5-5", for: .claude)

        let prefs2 = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.model(for: .openai), "gpt-4o")
        XCTAssertEqual(prefs2.model(for: .claude), "claude-haiku-5-5")
    }

    func testOllamaAcceptsAnyModelName() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.setModel("qwen3.5:9b", for: .ollama)
        XCTAssertEqual(prefs.model(for: .ollama), "qwen3.5:9b")
    }

    func testRetiredModelOfDynamicProviderIsNotMigrated() {
        defaults.set("gemini", forKey: "selectedProvider")
        defaults.set("gemini-1.5-flash", forKey: "selectedModel")
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedModel, TranslationProvider.gemini.defaultModel)
    }

    func testLegacyModelIsMigrated() {
        defaults.set("claude", forKey: "selectedProvider")
        defaults.set("claude-haiku-5-5", forKey: "selectedModel")
        let prefs = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedModel, "claude-haiku-5-5")
    }

    func testProviderChainOrderAndPersistence() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedProvider = .ollama
        prefs.setBackup(true, for: .claude)
        prefs.setBackup(true, for: .openai)
        prefs.setBackup(true, for: .ollama) // the default cannot be a backup
        XCTAssertEqual(prefs.providerChain, [.ollama, .claude, .openai])

        prefs.moveBackup(.openai, by: -1)
        let prefs2 = UserPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.providerChain, [.ollama, .openai, .claude])
    }

    func testMakeDefaultDemotesPreviousDefaultToFirstBackup() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.selectedProvider = .openai
        prefs.setBackup(true, for: .ollama)
        prefs.setBackup(true, for: .claude)

        prefs.makeDefault(.claude)
        XCTAssertEqual(prefs.providerChain, [.claude, .openai, .ollama])
    }

    func testOllamaHostNormalization() {
        let prefs = UserPreferences(defaults: defaults)
        prefs.ollamaHost = "192.168.1.10:11434/"
        XCTAssertEqual(prefs.resolvedOllamaHost, "http://192.168.1.10:11434")
    }
}
