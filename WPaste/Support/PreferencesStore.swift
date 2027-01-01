import Foundation

/// Minimal defaults abstraction so tests and the test host can run against
/// in-memory storage without touching the current user's preferences domain.
protocol PreferencesStore: AnyObject {
    func data(forKey defaultName: String) -> Data?
    func set(_ value: Any?, forKey defaultName: String)
    func bool(forKey defaultName: String) -> Bool
    func string(forKey defaultName: String) -> String?
    func object(forKey defaultName: String) -> Any?
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: PreferencesStore {}

final class InMemoryPreferences: PreferencesStore {
    private var storage: [String: Any] = [:]

    init(_ initial: [String: Any] = [:]) {
        storage = initial
    }

    func data(forKey defaultName: String) -> Data? { storage[defaultName] as? Data }
    func bool(forKey defaultName: String) -> Bool { storage[defaultName] as? Bool ?? false }
    func string(forKey defaultName: String) -> String? { storage[defaultName] as? String }
    func object(forKey defaultName: String) -> Any? { storage[defaultName] }

    func set(_ value: Any?, forKey defaultName: String) {
        if let value {
            storage[defaultName] = value
        } else {
            storage.removeValue(forKey: defaultName)
        }
    }

    func removeObject(forKey defaultName: String) {
        storage.removeValue(forKey: defaultName)
    }
}

/// File-backed preferences store used by the WPASTE_STORAGE_ROOT isolated
/// verification mode. Keeps all preference writes under the test root.
final class FilePreferencesStore: PreferencesStore {
    private let url: URL
    private let fileManager: FileManager
    private var storage: [String: Any]

    init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dictionary = plist as? [String: Any] {
            storage = dictionary
        } else {
            storage = [:]
        }
    }

    func data(forKey defaultName: String) -> Data? { storage[defaultName] as? Data }
    func bool(forKey defaultName: String) -> Bool {
        if let value = storage[defaultName] as? Bool { return value }
        return (storage[defaultName] as? NSNumber)?.boolValue ?? false
    }
    func string(forKey defaultName: String) -> String? { storage[defaultName] as? String }
    func object(forKey defaultName: String) -> Any? { storage[defaultName] }

    func set(_ value: Any?, forKey defaultName: String) {
        if let value {
            storage[defaultName] = value
        } else {
            storage.removeValue(forKey: defaultName)
        }
        persist()
    }

    func removeObject(forKey defaultName: String) {
        storage.removeValue(forKey: defaultName)
        persist()
    }

    private func persist() {
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: storage, format: .binary, options: 0)
            try data.write(to: url, options: .atomic)
        } catch {
            // Preferences writes are best-effort, matching UserDefaults behavior.
        }
    }
}
