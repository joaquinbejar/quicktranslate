import Foundation

/// Persists user preferences (provider, models, backups, system prompt) in UserDefaults.
final class UserPreferences: ObservableObject, @unchecked Sendable {
    private static let providerKey = "selectedProvider"
    private static let legacyModelKey = "selectedModel"
    private static let providerModelsKey = "providerModels"
    private static let backupProvidersKey = "backupProviders"
    private static let systemPromptKey = "systemPrompt"
    private static let anthropicWorkspaceIdKey = "anthropicWorkspaceId"
    private static let ollamaHostKey = "ollamaHost"

    /// Default system prompt used for LLM-based translation.
    static let defaultSystemPrompt = """
    You are a professional translator. \
    Translate the following text to {target_language}. \
    Return only the translated text without any explanation, prefix, or formatting. \
    Preserve the original formatting, line breaks, and markdown structure.
    """

    /// Default Ollama server URL: `OLLAMA_HOST` if set, otherwise the local default port.
    static var defaultOllamaHost: String {
        normalizedHost(ProcessInfo.processInfo.environment["OLLAMA_HOST"] ?? "http://localhost:11434")
    }

    private let defaults: UserDefaults

    /// The default translation provider, tried first.
    @Published var selectedProvider: TranslationProvider {
        didSet {
            defaults.set(selectedProvider.rawValue, forKey: Self.providerKey)
            // The default provider is never also a backup.
            backupProviders.removeAll { $0 == selectedProvider }
        }
    }

    /// The model chosen for each provider, keyed by provider raw value.
    @Published private var providerModels: [String: String] {
        didSet {
            defaults.set(providerModels, forKey: Self.providerModelsKey)
        }
    }

    /// Providers tried in order when the default provider fails.
    @Published var backupProviders: [TranslationProvider] {
        didSet {
            defaults.set(backupProviders.map(\.rawValue), forKey: Self.backupProvidersKey)
        }
    }

    /// The custom system prompt for LLM-based providers.
    @Published var systemPrompt: String {
        didSet {
            defaults.set(systemPrompt, forKey: Self.systemPromptKey)
        }
    }

    /// Optional Anthropic workspace ID, sent as `anthropic-workspace-id` for keys not scoped to a workspace.
    @Published var anthropicWorkspaceId: String {
        didSet {
            defaults.set(anthropicWorkspaceId, forKey: Self.anthropicWorkspaceIdKey)
        }
    }

    /// Base URL of the Ollama server (e.g. `http://192.168.1.10:11434`).
    @Published var ollamaHost: String {
        didSet {
            defaults.set(ollamaHost, forKey: Self.ollamaHostKey)
        }
    }

    /// The model of the default provider.
    var selectedModel: String {
        get { model(for: selectedProvider) }
        set { setModel(newValue, for: selectedProvider) }
    }

    /// The default provider followed by its backups, in the order they are tried.
    var providerChain: [TranslationProvider] {
        [selectedProvider] + backupProviders.filter { $0 != selectedProvider }
    }

    /// Creates a new UserPreferences instance.
    ///
    /// - Parameter defaults: The UserDefaults store to use. Defaults to `.standard`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let providerRaw = defaults.string(forKey: Self.providerKey) ?? TranslationProvider.openai.rawValue
        let provider = TranslationProvider(rawValue: providerRaw) ?? .openai

        var models = defaults.dictionary(forKey: Self.providerModelsKey) as? [String: String] ?? [:]
        // Migrate the single model setting used before per-provider models existed,
        // unless that model has since been dropped from the list.
        if models.isEmpty, let legacy = defaults.string(forKey: Self.legacyModelKey),
           provider.models.contains(legacy)
        {
            models[provider.rawValue] = legacy
        }

        let backups = (defaults.stringArray(forKey: Self.backupProvidersKey) ?? [])
            .compactMap(TranslationProvider.init(rawValue:))
            .filter { $0 != provider }

        self.selectedProvider = provider
        self.providerModels = models
        self.backupProviders = backups
        self.systemPrompt = defaults.string(forKey: Self.systemPromptKey) ?? Self.defaultSystemPrompt
        self.anthropicWorkspaceId = defaults.string(forKey: Self.anthropicWorkspaceIdKey) ?? ""
        self.ollamaHost = defaults.string(forKey: Self.ollamaHostKey) ?? Self.defaultOllamaHost
    }

    /// Returns the model configured for a provider, falling back to its default model.
    ///
    /// Providers with a dynamic model list (Ollama) accept any stored name.
    func model(for provider: TranslationProvider) -> String {
        guard let stored = providerModels[provider.rawValue], !stored.isEmpty else {
            return provider.defaultModel
        }
        if provider.hasDynamicModels || provider.models.contains(stored) {
            return stored
        }
        return provider.defaultModel
    }

    /// Stores the model to use for a provider.
    func setModel(_ model: String, for provider: TranslationProvider) {
        providerModels[provider.rawValue] = model
    }

    /// Whether the provider is part of the backup chain.
    func isBackup(_ provider: TranslationProvider) -> Bool {
        backupProviders.contains(provider)
    }

    /// Adds or removes a provider from the backup chain. The default provider cannot be a backup.
    func setBackup(_ enabled: Bool, for provider: TranslationProvider) {
        if enabled {
            guard provider != selectedProvider, !backupProviders.contains(provider) else { return }
            backupProviders.append(provider)
        } else {
            backupProviders.removeAll { $0 == provider }
        }
    }

    /// Moves a backup one position earlier (`offset: -1`) or later (`offset: 1`) in the chain.
    func moveBackup(_ provider: TranslationProvider, by offset: Int) {
        guard let index = backupProviders.firstIndex(of: provider) else { return }
        let target = index + offset
        guard backupProviders.indices.contains(target) else { return }
        backupProviders.swapAt(index, target)
    }

    /// Makes a provider the default. The previous default becomes the first backup.
    func makeDefault(_ provider: TranslationProvider) {
        let previous = selectedProvider
        guard provider != previous else { return }
        var backups = backupProviders.filter { $0 != provider }
        backups.insert(previous, at: 0)
        selectedProvider = provider
        backupProviders = backups
    }

    /// The Ollama host with a scheme and without a trailing slash.
    var resolvedOllamaHost: String {
        Self.normalizedHost(ollamaHost)
    }

    /// Returns the system prompt with `{target_language}` replaced by the given language name.
    ///
    /// - Parameter language: The target language display name (e.g., "English").
    /// - Returns: The resolved system prompt string.
    func resolvedPrompt(for language: String) -> String {
        systemPrompt.replacingOccurrences(of: "{target_language}", with: language)
    }

    /// Resets the system prompt to the default value.
    func resetPromptToDefault() {
        systemPrompt = Self.defaultSystemPrompt
    }

    /// Adds `http://` when the scheme is missing (as `OLLAMA_HOST` allows) and drops trailing slashes.
    private static func normalizedHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") {
            value = "http://" + value
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}
