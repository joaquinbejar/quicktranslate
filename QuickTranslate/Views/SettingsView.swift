import SwiftUI

/// Settings view for configuring providers, their order, models, API keys, and the system prompt.
struct SettingsView: View {
    @ObservedObject var preferences: UserPreferences

    /// The provider whose settings are shown; independent of which one is the default.
    @State private var editingProvider: TranslationProvider = .openai
    @State private var apiKeyInput = ""
    @State private var statusMessage = ""
    @State private var statusIsError = false
    @State private var isTesting = false
    @State private var showDeleteConfirmation = false
    @State private var showResetPromptConfirmation = false
    /// Models fetched from the API, keyed by provider; empty until loaded.
    @State private var fetchedModels: [TranslationProvider: [String]] = [:]
    @State private var isLoadingModels = false
    @State private var modelsTask: Task<Void, Never>?
    @State private var testTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                providerSection
                chainSection
                modelSection
                credentialsSection
                promptSection
            }
            .padding(24)
        }
        .frame(minWidth: 560, minHeight: 560)
        .onAppear {
            editingProvider = preferences.selectedProvider
            providerChanged()
        }
        .onChange(of: editingProvider) { _ in
            providerChanged()
        }
    }

    // MARK: - Provider Section

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Translation Provider")
                .font(.title2)
                .fontWeight(.semibold)

            Picker("Provider", selection: $editingProvider) {
                ForEach(TranslationProvider.allCases, id: \.self) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                if editingProvider == preferences.selectedProvider {
                    Label("Default provider", systemImage: "star.fill")
                        .foregroundColor(.accentColor)
                } else {
                    Button("Set as Default") {
                        preferences.makeDefault(editingProvider)
                    }

                    Toggle("Use as backup", isOn: Binding(
                        get: { preferences.isBackup(editingProvider) },
                        set: { preferences.setBackup($0, for: editingProvider) }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
            .font(.subheadline)
        }
    }

    // MARK: - Provider Order Section

    private var chainSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Provider Order")
                .font(.headline)

            Text("The default provider is tried first. If it fails, backups are tried in this order.")
                .font(.subheadline)
                .foregroundColor(.secondary)

            ForEach(Array(preferences.providerChain.enumerated()), id: \.element) { index, provider in
                HStack(spacing: 8) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                    Image(systemName: index == 0 ? "star.fill" : "arrow.turn.down.right")
                        .foregroundColor(index == 0 ? .accentColor : .secondary)
                        .frame(width: 16)
                    Text(provider.displayName)
                    if provider.supportsModelSelection {
                        Text(preferences.model(for: provider))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if index > 0 {
                        Button {
                            preferences.moveBackup(provider, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 1)

                        Button {
                            preferences.moveBackup(provider, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == preferences.providerChain.count - 1)

                        Button {
                            preferences.setBackup(false, for: provider)
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .help("Remove from backups")
                    }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
    }

    // MARK: - Model Section

    @ViewBuilder
    private var modelSection: some View {
        if editingProvider.supportsModelSelection {
            VStack(alignment: .leading, spacing: 8) {
                Text("Model")
                    .font(.headline)

                HStack {
                    Picker("Model", selection: modelBinding) {
                        ForEach(availableModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 300)

                    if editingProvider.hasDynamicModels {
                        Button("Refresh") {
                            loadModels()
                        }
                        .help("Fetch the current model list from \(editingProvider.displayName)")
                        if isLoadingModels {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Credentials Section

    @ViewBuilder
    private var credentialsSection: some View {
        if editingProvider.requiresApiKey {
            apiKeySection
        } else {
            ollamaServerSection
        }
    }

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(editingProvider.displayName) API Key")
                .font(.headline)

            HStack(spacing: 4) {
                Text("Get your API key at")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Button(editingProvider.apiKeyURL) {
                    if let url = URL(string: editingProvider.apiKeyURL) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.subheadline)
            }

            SecureField("Paste your API key here", text: $apiKeyInput)
                .textFieldStyle(.roundedBorder)

            if editingProvider == .claude {
                TextField("Workspace ID (optional, e.g. wrkspc_...)", text: $preferences.anthropicWorkspaceId)
                    .textFieldStyle(.roundedBorder)
                Text("Only needed if your key is not scoped to a workspace.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 12) {
                Button("Save") {
                    saveKey()
                }
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Test") {
                    testProvider()
                }
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !keyExists)

                Spacer()

                Button("Clear Key") {
                    showDeleteConfirmation = true
                }
                .foregroundColor(.red)
                .alert("Clear API Key?", isPresented: $showDeleteConfirmation) {
                    Button("Cancel", role: .cancel) {}
                    Button("Clear", role: .destructive) {
                        clearKey()
                    }
                } message: {
                    Text("This will remove your stored \(editingProvider.displayName) API key.")
                }
            }

            statusView
        }
    }

    private var ollamaServerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ollama Server")
                .font(.headline)

            Text("URL of the machine running Ollama. No API key is needed.")
                .font(.subheadline)
                .foregroundColor(.secondary)

            TextField("http://localhost:11434", text: $preferences.ollamaHost)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    loadModels()
                }

            HStack(spacing: 12) {
                Button("Load Models") {
                    loadModels()
                }

                Button("Test") {
                    testProvider()
                }
            }

            statusView
        }
    }

    @ViewBuilder
    private var statusView: some View {
        if !statusMessage.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: statusIsError ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundColor(statusIsError ? .red : .green)
                Text(statusMessage)
                    .font(.subheadline)
            }
        }

        if isTesting {
            ProgressView("Testing...")
                .font(.subheadline)
        }
    }

    // MARK: - System Prompt Section

    @ViewBuilder
    private var promptSection: some View {
        if editingProvider.supportsSystemPrompt {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("System Prompt")
                        .font(.headline)

                    Spacer()

                    Button("Reset to Default") {
                        showResetPromptConfirmation = true
                    }
                    .font(.subheadline)
                    .alert("Reset System Prompt?", isPresented: $showResetPromptConfirmation) {
                        Button("Cancel", role: .cancel) {}
                        Button("Reset", role: .destructive) {
                            preferences.resetPromptToDefault()
                        }
                    } message: {
                        Text("This will restore the default translation prompt.")
                    }
                }

                Text("Use `{target_language}` as a placeholder for the target language. Shared by all LLM providers.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                TextEditor(text: $preferences.systemPrompt)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 120)
                    .border(Color.secondary.opacity(0.3), width: 1)
                    .cornerRadius(4)
            }
        }
    }

    // MARK: - Helpers

    private var modelBinding: Binding<String> {
        Binding(
            get: { preferences.model(for: editingProvider) },
            set: { preferences.setModel($0, for: editingProvider) }
        )
    }

    /// Models offered in the picker; always includes the current one so the selection stays valid.
    private var availableModels: [String] {
        let fetched = fetchedModels[editingProvider] ?? []
        let base = fetched.isEmpty ? editingProvider.models : fetched
        let current = preferences.model(for: editingProvider)
        return base.contains(current) ? base : [current] + base
    }

    private var currentVault: KeychainVault {
        KeychainVault(serviceIdentifier: editingProvider.keychainServiceId)
    }

    private var keyExists: Bool {
        (try? currentVault.retrieve()) != nil
    }

    private func providerChanged() {
        // Results of the previous provider must not show up under this one.
        modelsTask?.cancel()
        testTask?.cancel()
        isLoadingModels = false
        isTesting = false
        loadExistingKey()
        // Ollama needs no key, so its list can always be loaded on open.
        if editingProvider == .ollama {
            loadModels()
        }
    }

    private func loadExistingKey() {
        apiKeyInput = ""
        statusMessage = ""
        guard editingProvider.requiresApiKey else { return }
        do {
            apiKeyInput = try currentVault.retrieve() ?? ""
        } catch {
            statusMessage = "Could not read the saved key: \(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func loadModels() {
        modelsTask?.cancel()
        isLoadingModels = true
        let provider = editingProvider
        let host = preferences.resolvedOllamaHost
        let typedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = typedKey.isEmpty && provider.requiresApiKey ? (try? currentVault.retrieve()) : typedKey
        let source = provider == .ollama ? host : provider.displayName

        modelsTask = Task { @MainActor in
            let result: Result<[String], Error>
            do {
                result = .success(try await LLMTranslator.fetchModels(
                    provider: provider, apiKey: apiKey, ollamaHost: host
                ))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            isLoadingModels = false
            // The address was edited while loading: this list belongs to another server.
            guard provider != .ollama || host == preferences.resolvedOllamaHost else { return }
            showModels(result, for: provider, source: source)
        }
    }

    private func showModels(_ result: Result<[String], Error>, for provider: TranslationProvider, source: String) {
        switch result {
        case .success(let models) where models.isEmpty:
            fetchedModels[provider] = nil
            statusMessage = "No models found on \(source)."
            statusIsError = true
        case .success(let models):
            fetchedModels[provider] = models
            statusMessage = "Found \(models.count) model(s) on \(source)."
            statusIsError = false
            // Ollama: pick an installed model if the stored one is not on this server.
            if provider == .ollama, !models.contains(preferences.model(for: .ollama)), let first = models.first {
                preferences.setModel(first, for: .ollama)
            }
        case .failure(let error):
            fetchedModels[provider] = nil
            statusMessage = "Could not load models from \(source): \(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func saveKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try currentVault.save(apiKey: trimmed)
            statusMessage = "API key saved successfully."
            statusIsError = false
        } catch {
            statusMessage = "Failed to save: \(error.localizedDescription)"
            statusIsError = true
        }
    }

    /// Tests only the provider being edited, without falling back to backups or saving the key.
    private func testProvider() {
        testTask?.cancel()
        isTesting = true
        statusMessage = ""
        let provider = editingProvider
        let typedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUnsaved = provider.requiresApiKey && !typedKey.isEmpty && typedKey != (try? currentVault.retrieve())

        let translator = TranslatorFactory.make(
            provider: provider,
            model: preferences.model(for: provider),
            preferences: preferences,
            apiKey: typedKey.isEmpty ? nil : typedKey
        )

        testTask = Task { @MainActor in
            let message: String
            let isError: Bool
            do {
                let request = TranslationRequest(sourceText: "Hello", targetLanguage: .spanish)
                let result = try await translator.translate(request)
                message = "Test passed: \"Hello\" → \"\(result.translatedText)\"."
                    + (isUnsaved ? " Click Save to keep this key." : "")
                isError = false
            } catch {
                message = "Test failed: \(error.localizedDescription)"
                isError = true
            }
            guard !Task.isCancelled else { return }
            statusMessage = message
            statusIsError = isError
            isTesting = false
        }
    }

    private func clearKey() {
        do {
            try currentVault.delete()
            apiKeyInput = ""
            statusMessage = "API key cleared."
            statusIsError = false
        } catch {
            statusMessage = "Failed to clear: \(error.localizedDescription)"
            statusIsError = true
        }
    }
}
