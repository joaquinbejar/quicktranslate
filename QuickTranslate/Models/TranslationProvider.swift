import Foundation

/// Supported translation API providers.
enum TranslationProvider: String, CaseIterable, Codable, Sendable {
    case openai
    case gemini
    case claude
    case deepl
    case ollama

    /// Human-readable display name.
    var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .claude: return "Anthropic Claude"
        case .deepl: return "DeepL"
        case .ollama: return "Ollama"
        }
    }

    /// Available models for this provider.
    ///
    /// For providers with `hasDynamicModels` the real list is fetched from the API;
    /// these entries are only the offline fallback.
    var models: [String] {
        switch self {
        case .openai:
            return ["gpt-5-mini", "gpt-5", "gpt-5-nano", "gpt-4.1-mini", "gpt-4.1"]
        case .gemini:
            return ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite"]
        case .claude:
            // Fixed list: user-scoped keys (sk-ant-usr-) cannot call GET /v1/models.
            return [
                "claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2",
                // Previous generation, still served.
                "claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-1",
            ]
        case .deepl:
            return ["default"]
        case .ollama:
            return ["muse-glimmer:30b-mlx"]
        }
    }

    /// Whether the model list is fetched from the provider at runtime instead of fixed.
    /// Any stored model name is accepted for these providers.
    var hasDynamicModels: Bool {
        switch self {
        case .openai, .gemini, .ollama: return true
        case .claude, .deepl: return false
        }
    }

    /// Whether this provider needs an API key stored in the Keychain.
    var requiresApiKey: Bool {
        self != .ollama
    }

    /// The default model for this provider.
    var defaultModel: String {
        models.first ?? "default"
    }

    /// Keychain service identifier for this provider's API key.
    var keychainServiceId: String {
        "com.quicktranslate.api-key.\(rawValue)"
    }

    /// Whether this provider supports custom system prompts.
    var supportsSystemPrompt: Bool {
        self != .deepl
    }

    /// Whether this provider supports model selection.
    var supportsModelSelection: Bool {
        self != .deepl
    }

    /// API endpoint URL for this provider.
    var apiURL: URL {
        switch self {
        case .openai:
            return URL(string: "https://api.openai.com/v1/chat/completions")!
        case .gemini:
            // Model name is appended at request time.
            return URL(string: "https://generativelanguage.googleapis.com/v1beta/models/")!
        case .claude:
            return URL(string: "https://api.anthropic.com/v1/messages")!
        case .deepl:
            return URL(string: "https://api-free.deepl.com/v2/translate")!
        case .ollama:
            // The real host comes from `UserPreferences.ollamaHost`.
            return URL(string: "http://localhost:11434/api/chat")!
        }
    }

    /// URL where users can obtain an API key for this provider.
    var apiKeyURL: String {
        switch self {
        case .openai: return "https://platform.openai.com/api-keys"
        case .gemini: return "https://aistudio.google.com/apikey"
        case .claude: return "https://console.anthropic.com/settings/keys"
        case .deepl: return "https://www.deepl.com/pro-api"
        case .ollama: return "https://ollama.com/download"
        }
    }
}
