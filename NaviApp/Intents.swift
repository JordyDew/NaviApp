import AppIntents

// Siri and the Shortcuts app (and so the Action button) reach the app through these intents.
// A new ObjectKind case only needs a line in `caseDisplayRepresentations`.

extension ObjectKind: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Object"

    static var caseDisplayRepresentations: [ObjectKind: DisplayRepresentation] = [
        .door: DisplayRepresentation(title: "deur", synonyms: ["een deur", "de deur", "uitgang"]),
        .seat: DisplayRepresentation(title: "zitplaats", synonyms: ["een zitplaats", "stoel", "een stoel", "bank", "plaats"]),
        .trashBin: DisplayRepresentation(title: "vuilbak", synonyms: ["een vuilbak", "vuilnisbak", "afvalbak", "prullenbak"]),
        .stairs: DisplayRepresentation(title: "trap", synonyms: ["een trap", "de trap", "trappen"]),
        .escalator: DisplayRepresentation(title: "roltrap", synonyms: ["een roltrap", "de roltrap"]),
        .crosswalk: DisplayRepresentation(title: "zebrapad", synonyms: ["een zebrapad", "het zebrapad", "oversteekplaats"]),
    ]
}

struct FindObjectIntent: AppIntent {
    static var title: LocalizedStringResource = "Zoek een object"
    static var description = IntentDescription("Zoekt het object met de camera en begeleidt je erheen.")
    static var openAppWhenRun = true

    @Parameter(title: "Object")
    var object: ObjectKind

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.startSearch(object)
        return .result()
    }
}

struct NextObjectIntent: AppIntent {
    static var title: LocalizedStringResource = "Volgende object"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.next()
        return .result()
    }
}

struct WhereIsItIntent: AppIntent {
    static var title: LocalizedStringResource = "Waar is het"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.repeatStatus()
        return .result()
    }
}

struct StopGuidanceIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop begeleiding"

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.stop()
        return .result()
    }
}

struct ToggleWatchIntent: AppIntent {
    static var title: LocalizedStringResource = "Obstakelwacht aan of uit"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.toggleWatchMode()
        return .result()
    }
}

struct ReadSignIntent: AppIntent {
    static var title: LocalizedStringResource = "Lees bordje"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.readSigns()
        return .result()
    }
}

struct DetourIntent: AppIntent {
    static var title: LocalizedStringResource = "Zoek een omweg"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.findDetour()
        return .result()
    }
}

struct NaviShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: FindObjectIntent(),
            phrases: [
                "Zoek \(\.$object) met \(.applicationName)",
                "Zoek een \(\.$object) met \(.applicationName)",
                "\(.applicationName) zoek \(\.$object)",
                "\(.applicationName) zoek een \(\.$object)",
            ],
            shortTitle: "Zoek object",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: NextObjectIntent(),
            phrases: ["Volgende in \(.applicationName)", "\(.applicationName) volgende"],
            shortTitle: "Volgende",
            systemImageName: "forward"
        )
        AppShortcut(
            intent: WhereIsItIntent(),
            phrases: ["Waar is het in \(.applicationName)", "\(.applicationName) waar is het"],
            shortTitle: "Waar is het",
            systemImageName: "location"
        )
        AppShortcut(
            intent: ReadSignIntent(),
            phrases: ["\(.applicationName) lees bordje", "\(.applicationName) lees", "Lees bordje met \(.applicationName)"],
            shortTitle: "Lees bordje",
            systemImageName: "text.viewfinder"
        )
        AppShortcut(
            intent: DetourIntent(),
            phrases: ["\(.applicationName) omweg", "Omweg met \(.applicationName)"],
            shortTitle: "Omweg",
            systemImageName: "arrow.triangle.turn.up.right.diamond"
        )
        AppShortcut(
            intent: ToggleWatchIntent(),
            phrases: ["\(.applicationName) obstakelwacht", "Obstakelwacht in \(.applicationName)"],
            shortTitle: "Obstakelwacht",
            systemImageName: "exclamationmark.triangle"
        )
        AppShortcut(
            intent: StopGuidanceIntent(),
            phrases: ["Stop \(.applicationName)", "\(.applicationName) stop"],
            shortTitle: "Stop",
            systemImageName: "stop"
        )
    }
}
