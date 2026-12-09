import Foundation
import Combine

/// 全局设置：非敏感字段进 UserDefaults，API Key 进 Keychain。
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var settings: AppSettings {
        didSet { persist() }
    }

    private let defaultsKey = "app.settings.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = .preset
        }
        normalizeProviders()
    }

    private func normalizeProviders() {
        for provider in ProviderID.allCases {
            if !settings.providers.contains(where: { $0.id == provider }) {
                switch provider {
                case .deepseek: settings.providers.append(.deepseekPreset)
                case .minimax: settings.providers.append(.minimaxPreset)
                }
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    func config(for provider: ProviderID) -> ProviderConfig {
        settings.providers.first(where: { $0.id == provider }) ?? ProviderConfig.deepseekPreset
    }

    func update(config: ProviderConfig) {
        guard let index = settings.providers.firstIndex(where: { $0.id == config.id }) else { return }
        settings.providers[index] = config
    }

    func apiKey(for provider: ProviderID) -> String {
        KeychainStore.get("api.\(provider.rawValue)") ?? ""
    }

    func setAPIKey(_ key: String, for provider: ProviderID) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainStore.delete("api.\(provider.rawValue)")
        } else {
            KeychainStore.set(trimmed, for: "api.\(provider.rawValue)")
        }
    }

    func hasKey(for provider: ProviderID) -> Bool {
        !apiKey(for: provider).isEmpty
    }
}
