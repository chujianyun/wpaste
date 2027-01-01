import Foundation

struct SettingsPersistence {
    private let defaults: PreferencesStore
    private let key = "WPaste.AppSettings.v1"

    init(defaults: PreferencesStore = UserDefaults.standard) {
        self.defaults = defaults
    }

    func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return .default }
        return settings
    }

    func save(_ settings: AppSettings) throws {
        defaults.set(try JSONEncoder().encode(settings), forKey: key)
    }
}

