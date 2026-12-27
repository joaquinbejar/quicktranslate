import Foundation
import os

/// Translation backend that uses LLM APIs (OpenAI, Gemini, Claude, Ollama).
///
/// Reads the selected provider, model, and system prompt from `UserPreferences`
/// and the API key from `KeychainVault`. Ollama needs no key and uses the configured host.
final class LLMTranslator: TranslationService {
    private let provider: TranslationProvider
    private let model: String
    private let keychainVault: KeychainVault
    private let preferences: UserPreferences
    private let apiKeyOverride: String?
    private let session: URLSession
    private let logger = Logger(subsystem: "com.quicktranslate", category: "LLMTranslator")

    /// Creates a new LLM translator.
    ///
    /// - Parameters:
    ///   - provider: The LLM provider to use (openai, gemini, claude, or ollama).
    ///   - model: The model identifier within the provider.
    ///   - keychainVault: Vault configured with the provider's keychain service ID.
    ///   - preferences: User preferences containing the system prompt.
    ///   - apiKey: Key to use instead of the stored one, or `nil`.
    ///   - session: URL session for network requests. Defaults to `.shared`.
    init(
        provider: TranslationProvider,
        model: String,
        keychainVault: KeychainVault,
        preferences: UserPreferences,
        apiKey: String? = nil,
        session: URLSession = .shared
    ) {
        apiKeyOverride = apiKey
        self.provider = provider
        self.model = model
        self.keychainVault = keychainVault
        self.preferences = preferences
        self.session = session
    }

    /// Translates the given request using the configured LLM provider.
    ///
    /// - Parameter request: The translation request.
    /// - Returns: A `TranslationResult` with translated text.
    /// - Throws: A `TranslationError` on failure.
    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        let apiKey: String
        if provider.requiresApiKey {
            guard let storedKey = try apiKeyOverride ?? keychainVault.retrieve() else {
                logger.error("No API key found for \(self.provider.displayName)")
                throw TranslationError.noApiKey
            }
            apiKey = storedKey
        } else {
            apiKey = ""
        }

        let (systemPrompt, workspaceId, ollamaHost) = await MainActor.run {
            (
                preferences.resolvedPrompt(for: request.targetLanguage.displayName),
                preferences.anthropicWorkspaceId.trimmingCharacters(in: .whitespacesAndNewlines),
                preferences.resolvedOllamaHost
            )
        }

        if provider == .ollama {
            try await checkOllamaIsReachable(host: ollamaHost)
        }

        logger.info("Translating via \(self.provider.displayName) (\(self.model)) to \(request.targetLanguage.displayName)")

        let (urlRequest, _) = try buildRequest(
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userText: request.sourceText,
            workspaceId: workspaceId,
            ollamaHost: ollamaHost
        )

        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await session.data(for: urlRequest)
        } catch {
            logger.error("Network error: \(error.localizedDescription)")
            throw TranslationError.networkError(underlying: error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranslationError.invalidResponse
        }

        logger.info("\(self.provider.displayName) responded with status \(httpResponse.statusCode)")

        switch httpResponse.statusCode {
        case 200:
            break
        case 401 where provider.requiresApiKey:
            throw TranslationError.invalidApiKey(detail: extractErrorMessage(from: responseData))
        case 429 where extractErrorCode(from: responseData) == "insufficient_quota":
            throw TranslationError.quotaExceeded
        case 429:
            throw TranslationError.rateLimited(detail: extractErrorMessage(from: responseData))
        default:
            let body = String(data: responseData, encoding: .utf8) ?? "unknown"
            logger.error("API error \(httpResponse.statusCode): \(body)")
            let message = extractErrorMessage(from: responseData) ?? String(body.prefix(200))
            throw TranslationError.apiError(statusCode: httpResponse.statusCode, message: message)
        }

        let answer = try extractText(from: responseData).trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty answer would delete the selection and stop the backups from being tried.
        guard !answer.isEmpty else {
            logger.error("\(self.provider.displayName) returned an empty translation")
            throw TranslationError.invalidResponse
        }
        let translatedText = Self.restoringOuterWhitespace(of: request.sourceText, in: answer)
        logger.info("Translation successful (\(translatedText.count) chars)")

        return TranslationResult(
            translatedText: translatedText,
            detectedSourceLanguage: nil
        )
    }

    /// Puts back the leading and trailing whitespace of the source, which models drop.
    ///
    /// Without it, translating a whole line would join it with the next one.
    static func restoringOuterWhitespace(of source: String, in text: String) -> String {
        let isSpace: (Character) -> Bool = { $0.isWhitespace }
        let leading = source.prefix(while: isSpace)
        let trailing = source.dropFirst(leading.count).reversed().prefix(while: isSpace).reversed()
        return leading + text + String(trailing)
    }

    /// Fails fast when the Ollama server is down, so the backups do not wait for the
    /// long timeout that loading a model needs.
    private func checkOllamaIsReachable(host: String) async throws {
        guard let url = URL(string: "\(host)/api/version") else {
            throw TranslationError.apiError(statusCode: 0, message: "Invalid Ollama server URL: \(host)")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        do {
            _ = try await session.data(for: request)
        } catch {
            logger.error("Ollama is not reachable: \(error.localizedDescription)")
            throw TranslationError.networkError(underlying: error)
        }
    }

    // MARK: - Request Building

    /// Answers arrive in one piece, so long texts need more than the default 60 seconds.
    private static let requestTimeout: TimeInterval = 180

    /// Largest context window requested from Ollama; it is held in the server's memory.
    private static let maxOllamaTokens = 65536

    /// Builds the URL request and body for the configured provider.
    private func buildRequest(
        apiKey: String,
        systemPrompt: String,
        userText: String,
        workspaceId: String,
        ollamaHost: String
    ) throws -> (URLRequest, Data) {
        switch provider {
        case .openai:
            return try buildOpenAIRequest(apiKey: apiKey, systemPrompt: systemPrompt, userText: userText)
        case .gemini:
            return try buildGeminiRequest(apiKey: apiKey, systemPrompt: systemPrompt, userText: userText)
        case .claude:
            return try buildClaudeRequest(
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                userText: userText,
                workspaceId: workspaceId
            )
        case .ollama:
            return try buildOllamaRequest(host: ollamaHost, systemPrompt: systemPrompt, userText: userText)
        case .deepl:
            fatalError("DeepL should use DeepLTranslator, not LLMTranslator")
        }
    }

    private func buildOpenAIRequest(
        apiKey: String,
        systemPrompt: String,
        userText: String
    ) throws -> (URLRequest, Data) {
        var request = URLRequest(url: provider.apiURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userText],
            ],
        ]
        // Reasoning models (gpt-5, o-series) reject any temperature other than the default.
        let isReasoningModel = model.hasPrefix("gpt-5") || model.range(of: "^o[0-9]", options: .regularExpression) != nil
        if !isReasoningModel {
            body["temperature"] = 0.3
        }

        let data = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = data
        return (request, data)
    }

    private func buildGeminiRequest(
        apiKey: String,
        systemPrompt: String,
        userText: String
    ) throws -> (URLRequest, Data) {
        guard let url = URL(string: "\(provider.apiURL.absoluteString)\(model):generateContent") else {
            throw TranslationError.apiError(statusCode: 0, message: "Invalid Gemini model name: \(model)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "system_instruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                ["role": "user", "parts": [["text": userText]]]
            ],
            "generation_config": [
                "temperature": 0.3
            ],
        ]

        let data = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = data
        return (request, data)
    }

    private func buildClaudeRequest(
        apiKey: String,
        systemPrompt: String,
        userText: String,
        workspaceId: String
    ) throws -> (URLRequest, Data) {
        var request = URLRequest(url: provider.apiURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        // Keys not scoped to a workspace must name the workspace explicitly.
        if !workspaceId.isEmpty {
            request.setValue(workspaceId, forHTTPHeaderField: "anthropic-workspace-id")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userText]
            ],
            // Translation needs little reasoning; low effort keeps it fast and cheap.
            "output_config": ["effort": "low"],
        ]
        // If the model declines, let the API retry on a fallback model (not available on Haiku).
        if !model.contains("haiku") {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }

        let data = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = data
        return (request, data)
    }

    private func buildOllamaRequest(
        host: String,
        systemPrompt: String,
        userText: String
    ) throws -> (URLRequest, Data) {
        guard let url = URL(string: "\(host)/api/chat") else {
            throw TranslationError.apiError(statusCode: 0, message: "Invalid Ollama server URL: \(host)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Local models may need to load into memory before the first answer.
        request.timeoutInterval = Self.requestTimeout

        // Ollama silently cuts prompts longer than its context window, so ask for a larger
        // one when the text and its translation may not fit in the 4096 token default.
        var options: [String: Any] = ["temperature": 0.3]
        let neededTokens = systemPrompt.utf8.count + userText.utf8.count
        guard neededTokens <= Self.maxOllamaTokens else { throw TranslationError.textTooLong }
        if neededTokens > 4096 {
            options["num_ctx"] = min((neededTokens / 4096 + 1) * 4096, Self.maxOllamaTokens)
        }

        let body: [String: Any] = [
            "model": model,
            "stream": false,
            // Skip the reasoning phase of thinking models.
            "think": false,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userText],
            ],
            "options": options,
        ]

        let data = try JSONSerialization.data(withJSONObject: body)
        request.httpBody = data
        return (request, data)
    }

    // MARK: - Model Discovery

    /// Lists the models a provider offers, for providers with `hasDynamicModels`.
    ///
    /// - Parameters:
    ///   - provider: OpenAI, Gemini, or Ollama.
    ///   - apiKey: API key for OpenAI and Gemini; ignored for Ollama.
    ///   - ollamaHost: Base URL of the Ollama server (e.g. `http://192.168.1.10:11434`).
    ///   - session: URL session for network requests. Defaults to `.shared`.
    /// - Returns: Model names usable for text generation, sorted alphabetically.
    static func fetchModels(
        provider: TranslationProvider,
        apiKey: String?,
        ollamaHost: String,
        session: URLSession = .shared
    ) async throws -> [String] {
        let urlString: String
        switch provider {
        case .ollama:
            urlString = "\(ollamaHost)/api/tags"
        case .openai:
            urlString = "https://api.openai.com/v1/models"
        case .gemini:
            urlString = "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"
        case .claude, .deepl:
            return provider.models
        }
        guard let url = URL(string: urlString) else {
            throw TranslationError.apiError(statusCode: 0, message: "Invalid server URL: \(urlString)")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        if provider.requiresApiKey {
            guard let apiKey, !apiKey.isEmpty else { throw TranslationError.noApiKey }
            if provider == .gemini {
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            } else {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationError.networkError(underlying: error)
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationError.invalidResponse
        }
        guard statusCode == 200 else {
            let error = json["error"] as? [String: Any]
            let message = error?["message"] as? String ?? json["error"] as? String ?? "HTTP \(statusCode)"
            throw TranslationError.apiError(statusCode: statusCode, message: message)
        }

        let names: [String]
        switch provider {
        case .ollama:
            names = (json["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        case .openai:
            // The list also holds embeddings, audio and image models; keep chat-capable ones.
            let excluded = ["audio", "realtime", "tts", "transcribe", "image", "embedding", "search", "moderation"]
            names = (json["data"] as? [[String: Any]] ?? [])
                .compactMap { $0["id"] as? String }
                .filter { id in
                    (id.hasPrefix("gpt-") || id.range(of: "^o[0-9]", options: .regularExpression) != nil)
                        && !excluded.contains { id.contains($0) }
                }
        case .gemini:
            names = (json["models"] as? [[String: Any]] ?? [])
                .filter { ($0["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") }
                .compactMap { ($0["name"] as? String)?.replacingOccurrences(of: "models/", with: "") }
        case .claude, .deepl:
            names = []
        }
        return names.sorted()
    }

    // MARK: - Error Extraction

    /// Extracts the machine-readable error code (OpenAI: `{"error": {"code": "..."}}`).
    private func extractErrorCode(from data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["error"] as? [String: Any])?["code"] as? String
    }

    /// Attempts to extract a human-readable error message from an API error response.
    private func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // OpenAI, Gemini and Claude: {"error": {"message": "..."}}
        if let error = json["error"] as? [String: Any], let msg = error["message"] as? String {
            return msg
        }
        // Ollama: {"error": "..."}
        if let msg = json["error"] as? String {
            return msg
        }

        return nil
    }

    // MARK: - Response Parsing

    /// Extracts the translated text from the provider's JSON response.
    private func extractText(from data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationError.invalidResponse
        }

        switch provider {
        case .openai:
            return try extractOpenAIText(json)
        case .gemini:
            return try extractGeminiText(json)
        case .claude:
            return try extractClaudeText(json)
        case .ollama:
            return try extractOllamaText(json)
        case .deepl:
            fatalError("DeepL should use DeepLTranslator, not LLMTranslator")
        }
    }

    /// Rejects answers that did not end normally: pasting one would lose the rest of the text.
    ///
    /// - Parameters:
    ///   - reason: The stop reason in the response. A missing one is accepted.
    ///   - completeValues: Reasons that mean the answer is complete.
    ///   - truncatedValues: Reasons that mean a token limit was reached.
    private func checkFinished(_ reason: Any?, completeValues: Set<String>, truncatedValues: Set<String>) throws {
        guard let reason = reason as? String, !completeValues.contains(reason) else { return }
        logger.error("\(self.provider.displayName) stopped early: \(reason)")
        throw truncatedValues.contains(reason)
            ? TranslationError.truncatedResponse
            : TranslationError.stoppedEarly(reason: reason)
    }

    private func extractOpenAIText(_ json: [String: Any]) throws -> String {
        guard
            let choices = json["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            logger.error("Failed to parse OpenAI response")
            throw TranslationError.invalidResponse
        }
        try checkFinished(first["finish_reason"], completeValues: ["stop"], truncatedValues: ["length"])
        return content
    }

    private func extractGeminiText(_ json: [String: Any]) throws -> String {
        guard
            let candidates = json["candidates"] as? [[String: Any]],
            let first = candidates.first
        else {
            logger.error("Failed to parse Gemini response")
            throw TranslationError.invalidResponse
        }
        // Checked first: a thinking model can use up its tokens before writing any part.
        try checkFinished(first["finishReason"], completeValues: ["STOP"], truncatedValues: ["MAX_TOKENS"])
        let content = first["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        return parts
            .filter { $0["thought"] as? Bool != true }
            .compactMap { $0["text"] as? String }
            .joined()
    }

    private func extractClaudeText(_ json: [String: Any]) throws -> String {
        if json["stop_reason"] as? String == "refusal" {
            let details = json["stop_details"] as? [String: Any]
            let explanation = details?["explanation"] as? String ?? "The model declined to translate this text."
            throw TranslationError.apiError(statusCode: 200, message: explanation)
        }
        try checkFinished(
            json["stop_reason"],
            completeValues: ["end_turn", "stop_sequence"],
            truncatedValues: ["max_tokens", "model_context_window_exceeded"]
        )
        // Current models may return thinking blocks before the answer; only text blocks matter.
        guard let contentArray = json["content"] as? [[String: Any]] else {
            logger.error("Failed to parse Claude response")
            throw TranslationError.invalidResponse
        }
        return contentArray
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
    }

    private func extractOllamaText(_ json: [String: Any]) throws -> String {
        guard
            let message = json["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            logger.error("Failed to parse Ollama response")
            throw TranslationError.invalidResponse
        }
        try checkFinished(json["done_reason"], completeValues: ["stop"], truncatedValues: ["length"])
        // Older servers ignore `think: false` and inline the reasoning in <think> tags.
        return content.replacingOccurrences(
            of: "<think>[\\s\\S]*?</think>",
            with: "",
            options: .regularExpression
        )
    }
}
