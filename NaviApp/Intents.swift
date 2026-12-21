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
        .elevator: DisplayRepresentation(title: "lift", synonyms: ["een lift", "de lift", "liftdeur"]),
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

/// Lift floors as Siri understands them.
enum LiftFloor: String, AppEnum {
    case minus3 = "-3", minus2 = "-2", minus1 = "-1", ground = "0"
    case one = "1", two = "2", three = "3", four = "4", five = "5"
    case six = "6", seven = "7", eight = "8", nine = "9", ten = "10"

    var floor: Int { Int(rawValue) ?? 0 }

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Verdieping"

    static var caseDisplayRepresentations: [LiftFloor: DisplayRepresentation] = [
        .minus3: DisplayRepresentation(title: "min 3", synonyms: ["-3", "min drie"]),
        .minus2: DisplayRepresentation(title: "min 2", synonyms: ["-2", "min twee"]),
        .minus1: DisplayRepresentation(title: "min 1", synonyms: ["-1", "min één", "kelder"]),
        .ground: DisplayRepresentation(title: "0", synonyms: ["nul", "gelijkvloers", "begane grond"]),
        .one: DisplayRepresentation(title: "1", synonyms: ["één", "een", "eerste"]),
        .two: DisplayRepresentation(title: "2", synonyms: ["twee", "tweede"]),
        .three: DisplayRepresentation(title: "3", synonyms: ["drie", "derde"]),
        .four: DisplayRepresentation(title: "4", synonyms: ["vier", "vierde"]),
        .five: DisplayRepresentation(title: "5", synonyms: ["vijf", "vijfde"]),
        .six: DisplayRepresentation(title: "6", synonyms: ["zes", "zesde"]),
        .seven: DisplayRepresentation(title: "7", synonyms: ["zeven", "zevende"]),
        .eight: DisplayRepresentation(title: "8", synonyms: ["acht", "achtste"]),
        .nine: DisplayRepresentation(title: "9", synonyms: ["negen", "negende"]),
        .ten: DisplayRepresentation(title: "10", synonyms: ["tien", "tiende"]),
    ]
}

struct FindLiftButtonIntent: AppIntent {
    static var title: LocalizedStringResource = "Zoek liftknop"
    static var openAppWhenRun = true

    @Parameter(title: "Verdieping")
    var floor: LiftFloor

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.findLiftButton(floor.floor)
        return .result()
    }
}

struct ReadLiftButtonsIntent: AppIntent {
    static var title: LocalizedStringResource = "Lees liftknoppen"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.startPanel()
        return .result()
    }
}

/// Listen for one command. No Siri phrase (the app has the maximum of ten), but it can
/// be put on the Action button through the Opdrachten app.
struct ListenIntent: AppIntent {
    static var title: LocalizedStringResource = "Luister naar één opdracht"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.listenOnce()
        return .result()
    }
}

struct ToggleNaviIntent: AppIntent {
    static var title: LocalizedStringResource = "Navi aan of uit"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Guide.shared.toggleNaviMode()
        return .result()
    }
}

struct NaviShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleNaviIntent(),
            phrases: ["\(.applicationName) Navi", "Navi aan met \(.applicationName)", "Start Navi in \(.applicationName)"],
            shortTitle: "Navi aan of uit",
            systemImageName: "figure.walk"
        )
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
            intent: FindLiftButtonIntent(),
            phrases: ["\(.applicationName) liftknop \(\.$floor)", "Zoek liftknop \(\.$floor) met \(.applicationName)"],
            shortTitle: "Zoek liftknop",
            systemImageName: "hand.point.up.left"
        )
        AppShortcut(
            intent: ReadLiftButtonsIntent(),
            phrases: ["\(.applicationName) liftknoppen", "Lees liftknoppen met \(.applicationName)"],
            shortTitle: "Lees liftknoppen",
            systemImageName: "list.number"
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
