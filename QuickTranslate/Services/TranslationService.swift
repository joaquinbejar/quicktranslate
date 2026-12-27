import Foundation
import os

/// Errors that can occur during translation.
enum TranslationError: Error, LocalizedError {
    /// No API key is configured.
    case noApiKey
    /// A network error occurred.
    case networkError(underlying: Error)
    /// The API returned an invalid or unexpected response.
    case invalidResponse
    /// The API rate limit has been exceeded.
    case rateLimited(detail: String? = nil)
    /// The selected text exceeds the maximum allowed length.
    case textTooLong
    /// The provider rejected the API key.
    case invalidApiKey(detail: String? = nil)
    /// The account has no quota or credit left.
    case quotaExceeded
    /// The provider stopped before finishing, so the translation is incomplete.
    case truncatedResponse
    /// The provider stopped for another reason, such as a content filter.
    case stoppedEarly(reason: String)
    /// The API returned an error with a specific message.
    case apiError(statusCode: Int, message: String)
    /// The default provider and every backup failed.
    case allProvidersFailed(summary: String)

    var errorDescription: String? {
        switch self {
        case .noApiKey:
            return "No API key configured. Open Settings to add your API key."
        case .networkError(let underlying):
            return Self.describe(underlying)
        case .invalidResponse:
            return "The provider returned no usable translation."
        case .invalidApiKey(let detail):
            return "The API key was rejected. Check it in Settings." + (detail.map { " \($0)" } ?? "")
        case .quotaExceeded:
            return "The account has no quota left. Check its plan or billing."
        case .truncatedResponse:
            return "The translation was cut off. Select less text and try again."
        case .stoppedEarly(let reason):
            return "The provider stopped before finishing the translation (\(reason))."
        case .rateLimited(let detail):
            return "Too many requests." + (detail.map { " \($0)" } ?? " Please wait a moment.")
        case .textTooLong:
            return "Selected text is too long to translate."
        case .apiError(let statusCode, let message):
            return "API error (\(statusCode)): \(message)"
        case .allProvidersFailed(let summary):
            return "All providers failed.\n\(summary)"
        }
    }

    /// Explains a network failure, which for a local server is rarely the internet connection.
    private static func describe(_ error: Error) -> String {
        guard let urlError = error as? URLError else {
            return "Network error: \(error.localizedDescription)"
        }
        let host = urlError.failingURL?.host ?? "the server"
        switch urlError.code {
        case .notConnectedToInternet:
            return "No internet connection."
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return "Could not connect to \(host). Check that it is running and the address is right."
        case .timedOut:
            return "\(host) did not answer in time."
        case .appTransportSecurityRequiresSecureConnection:
            return "macOS blocks unencrypted http to \(host). Use https or a local network address."
        default:
            return "Network error: \(urlError.localizedDescription)"
        }
    }
}

/// Contract for any translation backend.
protocol TranslationService: Sendable {
    /// Translates the given request and returns a result.
    ///
    /// - Parameter request: The translation request containing source text and target language.
    /// - Returns: A `TranslationResult` with the translated text and metadata.
    /// - Throws: A `TranslationError` if translation fails.
    func translate(_ request: TranslationRequest) async throws -> TranslationResult
}

/// Builds the translation service for a provider using the current preferences.
enum TranslatorFactory {
    /// Creates the backend for a single provider.
    ///
    /// - Parameter apiKey: Key to use instead of the stored one, to test it before saving.
    static func make(
        provider: TranslationProvider,
        model: String,
        preferences: UserPreferences,
        apiKey: String? = nil
    ) -> TranslationService {
        let vault = KeychainVault(serviceIdentifier: provider.keychainServiceId)
        switch provider {
        case .deepl:
            return DeepLTranslator(keychainVault: vault, apiKey: apiKey)
        case .openai, .gemini, .claude, .ollama:
            return LLMTranslator(
                provider: provider,
                model: model,
                keychainVault: vault,
                preferences: preferences,
                apiKey: apiKey
            )
        }
    }

    /// Creates a service that tries the default provider first and then each backup in order.
    @MainActor
    static func makeChain(preferences: UserPreferences) -> TranslationService {
        let candidates = preferences.providerChain.map { provider in
            let model = preferences.model(for: provider)
            let label = provider.supportsModelSelection ? "\(provider.displayName) (\(model))" : provider.displayName
            return FallbackTranslator.Candidate(
                label: label,
                service: make(provider: provider, model: model, preferences: preferences)
            )
        }
        return FallbackTranslator(candidates: candidates)
    }
}

/// Tries each candidate service in order and returns the first successful translation.
final class FallbackTranslator: TranslationService {
    /// A named translation backend in the chain.
    struct Candidate: Sendable {
        let label: String
        let service: TranslationService
    }

    private let candidates: [Candidate]
    private let logger = Logger(subsystem: "com.quicktranslate", category: "FallbackTranslator")

    /// Creates a fallback chain. The first candidate is the default provider.
    init(candidates: [Candidate]) {
        self.candidates = candidates
    }

    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        var failures: [(label: String, error: Error)] = []

        for candidate in candidates {
            do {
                let result = try await candidate.service.translate(request)
                if !failures.isEmpty {
                    logger.info("Backup \(candidate.label) succeeded after \(failures.count) failure(s)")
                }
                return result
            } catch {
                logger.error("\(candidate.label) failed: \(error.localizedDescription)")
                failures.append((candidate.label, error))
            }
        }

        // A single provider keeps its original, more specific error.
        if failures.count == 1, let only = failures.first {
            throw only.error
        }
        let summary = failures
            .map { "\($0.label): \($0.error.localizedDescription)" }
            .joined(separator: "\n")
        throw TranslationError.allProvidersFailed(summary: summary)
    }
}
