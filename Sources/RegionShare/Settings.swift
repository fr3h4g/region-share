import Foundation

@MainActor
enum Settings {
    static let outputSizes = [CGSize(width: 1280, height: 720), CGSize(width: 1920, height: 1080),
                              CGSize(width: 2560, height: 1440), CGSize(width: 3840, height: 2160)]

    static let frameRates = [15, 30, 60]

    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: ["outputHeight": 1080, "lockAspect": true, "showsCursor": true, "showsFrame": true,
                                     "frameRate": 60, "startOnLaunch": false, "lockRegion": false,
                                     "autoPause": true])
    }

    static var region: Region? {
        get { defaults.data(forKey: "region").flatMap { try? JSONDecoder().decode(Region.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "region") }
    }

    static private(set) var savedRegions: [SavedRegion] {
        get { defaults.data(forKey: "savedRegions").flatMap { try? JSONDecoder().decode([SavedRegion].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "savedRegions") }
    }

    /// Saving under an existing name replaces that region and keeps its place in the list.
    static func save(_ region: Region, as name: String) {
        if savedRegions.contains(where: { $0.name == name }) {
            updateSavedRegion(named: name) { $0.region = region }
        } else {
            savedRegions.append(SavedRegion(name: name, region: region))
        }
    }

    static func updateSavedRegion(named name: String, _ change: (inout SavedRegion) -> Void) {
        guard let index = savedRegions.firstIndex(where: { $0.name == name }) else { return }
        change(&savedRegions[index])
    }

    static func removeSavedRegion(named name: String) {
        savedRegions.removeAll { $0.name == name }
    }

    static let defaultShortcuts = Dictionary(uniqueKeysWithValues: Command.allCases.map { ($0.rawValue, $0.defaultShortcut) })

    /// Keyed by `Command.rawValue`. A command that is missing has no shortcut.
    static var shortcuts: [String: Shortcut] {
        get { defaults.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) } ?? defaultShortcuts }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "shortcuts") }
    }

    static var frameRate: Int { max(defaults.integer(forKey: "frameRate"), 1) }
    static var startOnLaunch: Bool { defaults.bool(forKey: "startOnLaunch") }

    static var privateApps: [PrivateApp] {
        get { defaults.data(forKey: "privateApps").flatMap { try? JSONDecoder().decode([PrivateApp].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "privateApps") }
    }

    static var autoPause: Bool { defaults.bool(forKey: "autoPause") }

    static var outputSize: CGSize {
        let height = defaults.integer(forKey: "outputHeight")
        return outputSizes.first { Int($0.height) == height } ?? outputSizes[1]
    }

    static var lockRegion: Bool {
        get { defaults.bool(forKey: "lockRegion") }
        set { defaults.set(newValue, forKey: "lockRegion") }
    }

    static var lockAspect: Bool { defaults.bool(forKey: "lockAspect") }

    static var showsCursor: Bool { defaults.bool(forKey: "showsCursor") }

    static var showsFrame: Bool { defaults.bool(forKey: "showsFrame") }
}
