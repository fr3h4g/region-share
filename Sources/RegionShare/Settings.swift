import Foundation

@MainActor
enum Settings {
    static let outputSizes = [CGSize(width: 1280, height: 720), CGSize(width: 1920, height: 1080),
                              CGSize(width: 2560, height: 1440), CGSize(width: 3840, height: 2160)]

    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: ["outputHeight": 1080, "lockAspect": true, "showsCursor": true, "showsFrame": true])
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
        let saved = SavedRegion(name: name, region: region)
        if let index = savedRegions.firstIndex(where: { $0.name == name }) {
            savedRegions[index] = saved
        } else {
            savedRegions.append(saved)
        }
    }

    static func removeSavedRegion(named name: String) {
        savedRegions.removeAll { $0.name == name }
    }

    static var outputSize: CGSize {
        get {
            let height = defaults.integer(forKey: "outputHeight")
            return outputSizes.first { Int($0.height) == height } ?? outputSizes[1]
        }
        set { defaults.set(Int(newValue.height), forKey: "outputHeight") }
    }

    static var lockAspect: Bool {
        get { defaults.bool(forKey: "lockAspect") }
        set { defaults.set(newValue, forKey: "lockAspect") }
    }

    static var showsCursor: Bool {
        get { defaults.bool(forKey: "showsCursor") }
        set { defaults.set(newValue, forKey: "showsCursor") }
    }

    static var showsFrame: Bool {
        get { defaults.bool(forKey: "showsFrame") }
        set { defaults.set(newValue, forKey: "showsFrame") }
    }
}
