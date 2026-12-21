import Combine
import Foundation
import Security

/// Everything the wearer can adjust, stored in UserDefaults.
final class NaviSettings: ObservableObject {
    static let shared = NaviSettings()

    private let store = UserDefaults.standard

    // MARK: Navi mode and voice commands
    @Published var wakeWord: String { didSet { store.set(wakeWord, forKey: "wakeWord") } }
    @Published var listenForWakeWord: Bool { didSet { store.set(listenForWakeWord, forKey: "listenForWakeWord") } }

    // MARK: What Navi mode reports by itself
    @Published var announceStairs: Bool { didSet { store.set(announceStairs, forKey: "announceStairs") } }
    @Published var announceCrosswalks: Bool { didSet { store.set(announceCrosswalks, forKey: "announceCrosswalks") } }
    @Published var announceDrops: Bool { didSet { store.set(announceDrops, forKey: "announceDrops") } }
    @Published var announceHeadHeight: Bool { didSet { store.set(announceHeadHeight, forKey: "announceHeadHeight") } }
    @Published var announceNearObstacles: Bool { didSet { store.set(announceNearObstacles, forKey: "announceNearObstacles") } }
    @Published var announceLifts: Bool { didSet { store.set(announceLifts, forKey: "announceLifts") } }
    @Published var announceDoubt: Bool { didSet { store.set(announceDoubt, forKey: "announceDoubt") } }

    // MARK: Distances (metres)
    @Published var nearObstacleDistance: Double { didSet { store.set(nearObstacleDistance, forKey: "nearObstacleDistance") } }
    @Published var headHeightDistance: Double { didSet { store.set(headHeightDistance, forKey: "headHeightDistance") } }
    @Published var dropDistance: Double { didSet { store.set(dropDistance, forKey: "dropDistance") } }

    // MARK: Sounds
    @Published var sounds: Bool { didSet { store.set(sounds, forKey: "sounds") } }
    @Published var stereoDirection: Bool { didSet { store.set(stereoDirection, forKey: "stereoDirection") } }
    @Published var wordWithSound: Bool { didSet { store.set(wordWithSound, forKey: "wordWithSound") } }
    @Published var soundVolume: Double { didSet { store.set(soundVolume, forKey: "soundVolume") } }

    // MARK: Speech
    @Published var useVoiceOverVoice: Bool { didSet { store.set(useVoiceOverVoice, forKey: "useVoiceOverVoice") } }
    @Published var voiceIdentifier: String { didSet { store.set(voiceIdentifier, forKey: "voiceIdentifier") } }
    /// 0...1, AVSpeechUtterance rate scale.
    @Published var speechRate: Double { didSet { store.set(speechRate, forKey: "speechRate") } }
    @Published var guidanceInterval: Double { didSet { store.set(guidanceInterval, forKey: "guidanceInterval") } }

    // MARK: Lift
    @Published var nameButtonUnderFinger: Bool { didSet { store.set(nameButtonUnderFinger, forKey: "nameButtonUnderFinger") } }

    // MARK: Battery
    @Published var batteryWarningLevel: Double { didSet { store.set(batteryWarningLevel, forKey: "batteryWarningLevel") } }
    @Published var saverMode: Bool { didSet { store.set(saverMode, forKey: "saverMode") } }

    // MARK: Cloud and privacy
    @Published var cloudDescriptions: Bool { didSet { store.set(cloudDescriptions, forKey: "cloudDescriptions") } }
    @Published var incidentReports: Bool { didSet { store.set(incidentReports, forKey: "incidentReports") } }

    private init() {
        // A local reference: nested functions may not touch self before init finishes.
        let defaults = UserDefaults.standard
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        func double(_ key: String, _ fallback: Double) -> Double { defaults.object(forKey: key) as? Double ?? fallback }
        func string(_ key: String, _ fallback: String) -> String { defaults.string(forKey: key) ?? fallback }

        wakeWord = string("wakeWord", "navi")
        listenForWakeWord = bool("listenForWakeWord", true)

        announceStairs = bool("announceStairs", true)
        announceCrosswalks = bool("announceCrosswalks", true)
        announceDrops = bool("announceDrops", true)
        announceHeadHeight = bool("announceHeadHeight", true)
        announceNearObstacles = bool("announceNearObstacles", true)
        announceLifts = bool("announceLifts", true)
        announceDoubt = bool("announceDoubt", true)

        nearObstacleDistance = double("nearObstacleDistance", 1.0)
        headHeightDistance = double("headHeightDistance", 1.5)
        dropDistance = double("dropDistance", 2.0)

        sounds = bool("sounds", true)
        stereoDirection = bool("stereoDirection", true)
        wordWithSound = bool("wordWithSound", true)
        soundVolume = double("soundVolume", 0.7)

        useVoiceOverVoice = bool("useVoiceOverVoice", false)
        voiceIdentifier = string("voiceIdentifier", "")
        speechRate = double("speechRate", 0.55)
        guidanceInterval = double("guidanceInterval", 6)

        nameButtonUnderFinger = bool("nameButtonUnderFinger", true)

        batteryWarningLevel = double("batteryWarningLevel", 0.2)
        saverMode = bool("saverMode", false)

        cloudDescriptions = bool("cloudDescriptions", false)
        incidentReports = bool("incidentReports", true)
    }
}

/// Stores the Claude API key in the Keychain, never in UserDefaults.
enum APIKeyStore {
    private static let service = "naviapp.claude"
    private static let account = "api-key"

    static var key: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    static func save(_ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
