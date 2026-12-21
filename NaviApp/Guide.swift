import ARKit
import Combine
import simd
import UIKit

/// One physical object seen one or more times, fixed in ARKit world space.
struct Candidate {
    let id = UUID()
    var position: simd_float3
    var hits: Int
    var occupiedScore: Float
    var lastSeen: TimeInterval
    /// Height above the floor, summed over sightings (stairs: up or down).
    var heightSum: Float = 0
    var heightCount: Float = 0
    /// Smoothed step motion (escalators), positive = away from the wearer.
    var motion: Float = 0
    var motionCount = 0
    /// Share of sightings that looked like a lift door.
    var liftScore: Float = 0
    var liftSamples = 0

    var confirmed: Bool { hits >= 2 }
    var occupied: Bool { occupiedScore > 0.5 }
    var looksLikeLift: Bool { liftSamples >= 2 && liftScore > 0.3 }
    var meanHeight: Float? { heightCount > 0 ? heightSum / heightCount : nil }
    var moving: Bool { motionCount >= 3 && abs(motion) > 0.01 }
}

/// A sighting from one camera frame, before it is placed in the world.
private struct Sighting {
    enum Place {
        case point(simd_float3)
        case ray(origin: simd_float3, direction: simd_float3)
    }
    let place: Place
    let occupied: Bool
    var motion: Float? = nil
    var liftEvidence: Bool? = nil
}

/// Finds an object with the camera and guides the wearer to it by speech.
/// All state lives on the main thread; detection runs on `detectQueue`.
final class Guide: NSObject, ObservableObject, ARSessionDelegate {
    static let shared = Guide()

    /// `watching`: the camera runs only for head-height obstacle warnings.
    /// `reading`: started from idle only to read a sign. `detour`: walking around an obstacle.
    /// `button`: guiding a finger to a lift button. `panel`: naming the button under the finger.
    enum Phase { case idle, watching, searching, guiding, reading, detour, button, panel }

    /// A walk around an obstacle, in one or more legs.
    private struct Detour {
        var heading: simd_float3       // the direction the wearer wants to go
        var previous: Phase            // what to return to afterwards
        var waypoint: simd_float3?     // nil while planning
        var requestedAt: TimeInterval?
        var legs = 0
        var planning = false
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = "Klaar. Kies wat je zoekt."
    @Published private(set) var kind: ObjectKind = .door
    /// The obstacle watch stays on between searches until it is switched off.
    @Published private(set) var watchMode = false
    /// Navi mode: looks around continuously, reports by itself and listens for "Navi ...".
    @Published private(set) var naviMode = false
    /// Head-height warnings while searching or guiding (always on in watch mode).
    @Published var headWarnings = UserDefaults.standard.object(forKey: "headWarnings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headWarnings, forKey: "headWarnings") }
    }

    // Tuning
    private let detectionInterval: TimeInterval = 0.25
    private let searchTimeout: TimeInterval = 25
    private let gatherTime: TimeInterval = 0.75
    private let arrivalAngle: Float = 35
    private let maxRange: Float = 15

    private let session = ARSession()
    private let speaker = Speaker()
    private let detector = Detector()
    private let detectQueue = DispatchQueue(label: "naviapp.detect", qos: .userInitiated)
    private let earcons = EarconPlayer()
    private lazy var obstacles = ObstacleWatcher(earcons: earcons)
    private lazy var patrol = Patrol(detector: detector, queue: detectQueue)
    private let listener = VoiceCommandListener()
    private let incidents = IncidentLog()
    private var lastBatteryCheck: TimeInterval = 0
    private var warnedBattery = false
    private var describeRequested = false
    private var describeAskedAt: TimeInterval?
    private var describing = false
    private var incidentRequested = false
    // Lift panel: naming the button under the finger
    private var panelDescribed = false
    private var lastPanelFloor: Int?
    private var lastFingerSeen: TimeInterval = 0
    private let space = SpaceMap()
    private let readQueue = DispatchQueue(label: "naviapp.read", qos: .userInitiated)

    private var detour: Detour?
    private var readRequestedAt: TimeInterval?
    private var readRequested = false
    private var readsLiftButtons = false
    private var reading = false

    // Lift button guidance
    private var buttonFloor = 0
    private var buttonStart: TimeInterval?
    private var buttonBusy = false
    private var lastButtonRun: TimeInterval = 0
    private var lastButtonSpeech: TimeInterval = 0
    private var saidButtonMissing = false
    /// Guidance stays quiet until then, so a sign being read out is not cut off.
    private var quietUntil: TimeInterval = 0

    private var candidates: [Candidate] = []
    private var targetID: UUID?
    private var skipped: Set<UUID> = []
    private var searchStart: TimeInterval?
    private var firstConfirmedAt: TimeInterval?
    private var saidOnlyOccupied = false
    private var detecting = false
    private var lastDetection: TimeInterval = 0
    private var latestCamera: ARCamera?
    private var latestTime: TimeInterval = 0
    /// The previous detection frame, to measure escalator motion.
    private var previousPixels: CVPixelBuffer?

    // Guidance speech state
    private var stableBucket = 0
    private var pendingBucket = 0
    private var pendingSince: TimeInterval = 0
    private var lastSpokenDistance: Float = 0
    private var lastSpokenAt: TimeInterval = 0
    private var limitedSince: TimeInterval?
    private var warnedTracking = false

    override init() {
        super.init()
        session.delegate = self
        obstacles.onAlert = { [weak self] alert, angle, distance in
            self?.obstacleAlert(alert, angle: angle, distance: distance)
        }
        patrol.onItem = { [weak self] item in
            self?.patrolItem(item)
        }
        listener.onCommand = { [weak self] command in
            self?.handle(command)
        }
        listener.onUnavailable = { [weak self] reason in
            self?.announce(reason, interrupt: true)
        }
    }

    // MARK: - Commands

    func startSearch(_ newKind: ObjectKind) {
        guard ARWorldTrackingConfiguration.isSupported else {
            announce("Dit toestel ondersteunt geen ARKit.", interrupt: true)
            return
        }
        guard detector != nil else {
            announce("Het herkenningsmodel ontbreekt in deze versie van de app.", interrupt: true)
            return
        }
        if phase == .idle { runSession() }
        kind = newKind
        detour = nil
        candidates = []
        targetID = nil
        skipped = []
        searchStart = nil
        firstConfirmedAt = nil
        saidOnlyOccupied = false
        phase = .searching
        UIApplication.shared.isIdleTimerDisabled = true
        announce("Ik zoek een \(newKind.singular). Draai langzaam rond.", interrupt: true)
    }

    func next() {
        guard phase == .guiding, let current = targetID else {
            announce("Er is nog niets gevonden.", interrupt: true)
            return
        }
        skipped.insert(current)
        if !selectTarget(announcePrefix: "Volgende \(kind.singular)") {
            skipped.remove(current)
            announce("Geen andere \(kind.singular) gevonden.", interrupt: true)
        }
    }

    func repeatStatus() {
        if phase == .guiding, let target = currentTarget, let camera = latestCamera {
            let r = Geometry.relative(target.position, from: camera.transform)
            say("\(capitalizedFirst(describe(target))), \(Phrases.distance(r.distance)), \(Phrases.direction(r.angle)).", interrupt: true)
            lastSpokenDistance = r.distance
            lastSpokenAt = latestTime
        } else {
            speaker.say(status, interrupt: true)
        }
    }

    /// Stops a search; with the obstacle watch on and no search running, stops the watch.
    func stop() {
        if watchMode, phase != .idle, phase != .watching {
            finish()
            announce(naviMode ? "Gestopt. Navi blijft aan." : "Gestopt. Obstakelwacht blijft aan.", interrupt: true)
        } else {
            if naviMode { setNaviMode(false); return }
            watchMode = false
            finish()
            announce("Gestopt.", interrupt: true)
        }
    }

    func setWatchMode(_ on: Bool) {
        if on {
            guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
                announce("Obstakelwacht heeft een iPhone met LiDAR nodig.", interrupt: true)
                return
            }
            watchMode = true
            if phase == .idle {
                runSession()
                phase = .watching
            }
            UIApplication.shared.isIdleTimerDisabled = true
            announce("Obstakelwacht aan. Ik piep bij obstakels op hoofdhoogte.", interrupt: true)
        } else {
            if naviMode { setNaviMode(false); return }
            watchMode = false
            if phase == .watching { finish() }
            announce("Obstakelwacht uit.", interrupt: true)
        }
    }

    // MARK: - Navi mode

    func toggleNaviMode() { setNaviMode(!naviMode) }

    func setNaviMode(_ on: Bool) {
        if on {
            guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
                announce("Navi heeft een iPhone met LiDAR nodig.", interrupt: true)
                return
            }
            naviMode = true
            watchMode = true
            warnedBattery = false
            patrol.reset()
            UIDevice.current.isBatteryMonitoringEnabled = true
            if phase == .idle {
                runSession()
                phase = .watching
            }
            UIApplication.shared.isIdleTimerDisabled = true
            let wake = NaviSettings.shared.wakeWord
            if NaviSettings.shared.listenForWakeWord {
                listener.start()
                announce("Navi aan. Zeg \(wake) en dan wat je wil.", interrupt: true)
            } else {
                announce("Navi aan.", interrupt: true)
            }
        } else {
            naviMode = false
            watchMode = false
            listener.stop()
            UIDevice.current.isBatteryMonitoringEnabled = false
            finish()
            announce("Navi uit.", interrupt: true)
        }
    }

    /// Starts or stops listening when the setting changes while Navi mode is on.
    func listeningSettingChanged() {
        guard naviMode else { return }
        if NaviSettings.shared.listenForWakeWord { listener.start() } else { listener.stop() }
    }

    private func handle(_ command: VoiceCommand) {
        incidents.record("Gehoord: \(command)")
        switch command {
        case .find(let kind): startSearch(kind)
        case .next: next()
        case .whereIsIt: repeatStatus()
        case .readSign: readSigns()
        case .liftButtons: startPanel()
        case .liftButton(let floor): findLiftButton(floor)
        case .detour: findDetour()
        case .describe: describeScene()
        case .incident: reportIncident()
        case .saver:
            NaviSettings.shared.saverMode.toggle()
            announce(NaviSettings.shared.saverMode ? "Spaarstand aan." : "Spaarstand uit.", interrupt: true)
        case .watch: toggleWatchMode()
        case .stop: stop()
        case .naviOff: setNaviMode(false)
        case .unknown: announce("Dat begreep ik niet.", interrupt: true)
        }
    }

    private func sideWord(_ angle: Float) -> String {
        abs(angle) < 20 ? "voor je" : angle < 0 ? "links" : "rechts"
    }

    private func patrolItem(_ item: Patrol.Item) {
        guard let camera = latestCamera else { return }
        let r = Geometry.relative(item.position, from: camera.transform)
        let pan = EarconPlayer.pan(forAngle: r.angle)
        var words: String
        var urgent = false
        switch item.kind {
        case .stairs:
            let h = item.height ?? 0
            earcons.play(h > 0.15 ? .stairsUp : h < -0.15 ? .stairsDown : .stairsUnknown, pan: pan)
            words = (item.doubtful ? "Mogelijk trap" : "Trap") + (h > 0.15 ? " omhoog" : h < -0.15 ? " omlaag" : "")
            urgent = h < -0.15
        case .crosswalk:
            earcons.play(.crosswalk, pan: pan)
            words = "Zebrapad"
        case .lift:
            earcons.play(.lift, pan: pan)
            words = "Lift"
        }
        words += ", \(sideWord(r.angle)), \(Phrases.distance(r.distance))"
        incidents.record("Gemeld: \(words)")
        if NaviSettings.shared.wordWithSound {
            say(words + ".", interrupt: urgent)
        }
    }

    private func obstacleAlert(_ alert: ObstacleWatcher.Alert, angle: Float, distance: Float) {
        incidents.record("Obstakel: \(alert), \(Phrases.distance(distance)), \(sideWord(angle))")
        // The sound says enough for obstacles; a drop is worth a word.
        if alert == .drop, NaviSettings.shared.wordWithSound {
            say("Opgelet, rand naar beneden, \(sideWord(angle)).", interrupt: true)
        }
    }

    private var obstacleOptions: ObstacleWatcher.Options {
        let settings = NaviSettings.shared
        if naviMode {
            return ObstacleWatcher.Options(headHeight: settings.announceHeadHeight,
                                           near: settings.announceNearObstacles,
                                           drop: settings.announceDrops)
        }
        return ObstacleWatcher.Options(headHeight: true, near: false, drop: false)
    }

    private func checkBattery(now: TimeInterval) {
        guard naviMode, now - lastBatteryCheck >= 30 else { return }
        lastBatteryCheck = now
        let settings = NaviSettings.shared
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return }
        if level > Float(settings.batteryWarningLevel) + 0.05 { warnedBattery = false }
        if !warnedBattery, level <= Float(settings.batteryWarningLevel), !settings.saverMode {
            warnedBattery = true
            let wake = settings.wakeWord
            announce("Batterij \(Int(level * 100)) procent. Zeg \(wake) zuinig voor de spaarstand.", interrupt: true)
        }
    }

    // MARK: - Describe and incident report

    func describeScene() {
        guard NaviSettings.shared.cloudDescriptions else {
            announce("Beschrijven via Claude staat uit. Zet het aan in de instellingen.", interrupt: true)
            return
        }
        guard APIKeyStore.key != nil else {
            announce("Er is nog geen sleutel voor Claude ingevuld in de instellingen.", interrupt: true)
            return
        }
        if phase == .idle {
            runSession()
            phase = .reading
            UIApplication.shared.isIdleTimerDisabled = true
        }
        describeRequested = true
        describeAskedAt = nil
    }

    private func startDescribing(_ frame: ARFrame) {
        describeRequested = false
        guard !describing, let jpeg = SceneDescriber.jpeg(from: frame.capturedImage) else { return }
        describing = true
        announce("Ik stuur een beeld naar Claude.", interrupt: true)
        SceneDescriber.describe(jpeg: jpeg) { [weak self] result in
            guard let self else { return }
            self.describing = false
            switch result {
            case .success(let text): self.announce(text, interrupt: true)
            case .failure(.noKey): self.announce("Er is geen sleutel voor Claude ingevuld.", interrupt: true)
            case .failure(.network): self.announce("Geen verbinding met Claude.", interrupt: true)
            case .failure(.refused): self.announce("Claude wou dit beeld niet beschrijven.", interrupt: true)
            case .failure(.bad(let reason)): self.announce("Beschrijven lukte niet: \(reason)", interrupt: true)
            }
            self.quietUntil = self.latestTime + 8
            if self.phase == .reading { self.finish() }
        }
    }

    func reportIncident() {
        guard NaviSettings.shared.incidentReports else {
            announce("Foute meldingen bewaren staat uit.", interrupt: true)
            return
        }
        if phase == .idle {
            // Nothing running: save the log without a picture.
            saveIncident(picture: nil)
            return
        }
        incidentRequested = true
    }

    private func saveIncident(picture: Data?) {
        incidentRequested = false
        let extra = "Stand: \(phase), object: \(kind.singular), laatste melding: \(status)"
        if incidents.save(picture: picture, extra: extra) != nil {
            announce("Foute melding bewaard.", interrupt: true)
        } else {
            announce("Bewaren lukte niet.", interrupt: true)
        }
    }

    // MARK: - Lift panel

    /// "Navi, knoppen": reads the buttons, then names the button under the finger.
    func startPanel() {
        guard NaviSettings.shared.nameButtonUnderFinger else {
            readLiftButtons()
            return
        }
        guard ARWorldTrackingConfiguration.isSupported else { return }
        if phase == .idle { runSession() }
        detour = nil
        targetID = nil
        phase = .panel
        panelDescribed = false
        lastPanelFloor = nil
        lastFingerSeen = latestTime
        buttonStart = nil
        UIApplication.shared.isIdleTimerDisabled = true
        announce("Knoppen. Richt je borst naar het paneel.", interrupt: true)
    }

    private func updatePanel(_ frame: ARFrame, now: TimeInterval) {
        if buttonStart == nil { buttonStart = now; lastFingerSeen = now }
        guard !buttonBusy, now - lastButtonRun >= 0.25 else { return }
        buttonBusy = true
        lastButtonRun = now
        let pixels = frame.capturedImage
        readQueue.async { [weak self] in
            let reading = LiftPanel.read(pixels, findFinger: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.buttonBusy = false
                guard self.phase == .panel else { return }
                self.handlePanel(reading, now: now)
            }
        }
    }

    private func handlePanel(_ reading: LiftPanel.Reading, now: TimeInterval) {
        if !panelDescribed, reading.buttons.count >= 2 {
            panelDescribed = true
            announce(LiftPanel.describe(reading.buttons) + " Breng je vinger naar het paneel.", interrupt: true)
            lastFingerSeen = now
            return
        }
        if let finger = reading.fingertip {
            lastFingerSeen = now
            let under = reading.buttons
                .filter { $0.box.insetBy(dx: -$0.box.width * 0.6, dy: -$0.box.height * 0.6).contains(finger) }
                .min { hypot($0.box.midX - finger.x, $0.box.midY - finger.y) < hypot($1.box.midX - finger.x, $1.box.midY - finger.y) }
            if let under, under.floor != lastPanelFloor {
                lastPanelFloor = under.floor
                say(LiftPanel.spoken(under.floor), interrupt: true)
            }
        } else if now - lastFingerSeen > 60 {
            finish()
            announce("Knoppen gestopt.", interrupt: true)
        } else if !panelDescribed, now - (buttonStart ?? now) > 8 {
            panelDescribed = true
            announce("Ik zie geen liftknoppen. Ga dichter bij het paneel staan.", interrupt: true)
        }
    }

    func toggleWatchMode() { setWatchMode(!watchMode) }

    /// Reads the signs in view, biggest first, with where they are.
    func readSigns() {
        guard ARWorldTrackingConfiguration.isSupported else {
            announce("Dit toestel ondersteunt geen ARKit.", interrupt: true)
            return
        }
        if phase == .idle {
            runSession()
            phase = .reading
            UIApplication.shared.isIdleTimerDisabled = true
        }
        readRequested = true
        readsLiftButtons = false
        readRequestedAt = nil
        announce("Ik lees.", interrupt: true)
    }

    /// Reads the lift buttons in view, top to bottom.
    func readLiftButtons() {
        readSigns()
        readsLiftButtons = true
    }

    /// Guides the index finger to the button for `floor`.
    func findLiftButton(_ floor: Int) {
        guard ARWorldTrackingConfiguration.isSupported else {
            announce("Dit toestel ondersteunt geen ARKit.", interrupt: true)
            return
        }
        if phase == .idle { runSession() }
        detour = nil
        targetID = nil
        phase = .button
        buttonFloor = floor
        buttonStart = nil
        saidButtonMissing = false
        lastButtonSpeech = 0
        UIApplication.shared.isIdleTimerDisabled = true
        announce("Ik zoek knop \(LiftPanel.spoken(floor)). Richt je borst naar het paneel.", interrupt: true)
    }

    /// Finds a free way around what is in front, towards the object being guided to
    /// or else straight ahead, and guides along it.
    func findDetour() {
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            announce("Een omweg zoeken heeft een iPhone met LiDAR nodig.", interrupt: true)
            return
        }
        if phase == .detour, let current = detour {
            // Asked again mid-detour: plan afresh from here.
            detour = Detour(heading: current.heading, previous: current.previous)
            detour?.requestedAt = latestTime
            return
        }
        var previous = phase
        if phase == .idle {
            runSession()
            previous = .idle
            UIApplication.shared.isIdleTimerDisabled = true
            announce("Even kijken. Blijf staan en kijk rustig rond.", interrupt: true)
        } else {
            announce("Even kijken.", interrupt: true)
        }
        detour = Detour(heading: simd_float3(0, 0, 0), previous: previous)
        phase = .detour
    }

    // MARK: - Session

    private func runSession() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = [.horizontal, .vertical]
        // Smoothed depth for placing objects, raw depth for fast obstacle warnings.
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        obstacles.reset()
        space.reset()
        patrol.reset()
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Ends a search. The session keeps running in watch mode.
    private func finish() {
        targetID = nil
        detour = nil
        readRequested = false
        previousPixels = nil
        lastPanelFloor = nil
        if watchMode {
            phase = .watching
            return
        }
        session.pause()
        obstacles.reset()
        space.reset()
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard phase != .idle else { return }
        let now = frame.timestamp
        latestCamera = frame.camera
        latestTime = now
        if searchStart == nil { searchStart = now }

        space.process(frame)
        if naviMode || phase == .watching || headWarnings {
            obstacles.process(frame, floorY: space.floorHeight, options: obstacleOptions)
        }
        if naviMode, phase == .watching {
            patrol.process(frame, floorY: space.floorHeight)
        }
        checkBattery(now: now)
        if describeRequested {
            // Give a freshly started camera a moment to expose.
            if describeAskedAt == nil { describeAskedAt = now }
            if let asked = describeAskedAt, now - asked >= 0.7 { startDescribing(frame) }
        }
        if incidentRequested { saveIncident(picture: SceneDescriber.jpeg(from: frame.capturedImage, maxSide: 960)) }

        let tracking = checkTracking(frame.camera, now: now)
        let objectPhase = phase == .detour ? (detour?.previous ?? .idle) : phase
        let looking = objectPhase == .searching || objectPhase == .guiding
        if looking, tracking, !detecting, now - lastDetection >= detectionInterval {
            startDetection(frame, now: now)
        }

        if readRequested, !reading {
            if readRequestedAt == nil { readRequestedAt = now }
            // Text needs no tracking, but give the camera a moment to expose.
            if let asked = readRequestedAt, now - asked >= 0.5 {
                startReading(frame)
            }
        }

        switch phase {
        case .searching: evaluateSearch(now: now)
        case .guiding: updateGuidance(camera: frame.camera, now: now)
        case .detour: updateDetour(camera: frame.camera, now: now, tracking: tracking)
        case .button: updateButton(frame, now: now)
        case .panel: updatePanel(frame, now: now)
        case .idle, .watching, .reading: break
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        watchMode = false
        finish()
        announce("De camera werkt niet: \(error.localizedDescription)", interrupt: true)
    }

    /// Returns true while tracking is normal; warns once if it stays degraded during guidance.
    private func checkTracking(_ camera: ARCamera, now: TimeInterval) -> Bool {
        if case .normal = camera.trackingState {
            limitedSince = nil
            warnedTracking = false
            return true
        }
        if limitedSince == nil { limitedSince = now }
        if phase == .guiding || phase == .detour, !warnedTracking, let since = limitedSince, now - since > 2 {
            say("Positie onzeker. Beweeg rustig of draai even rond.", interrupt: true)
            warnedTracking = true
        }
        return false
    }

    // MARK: - Detection

    private func startDetection(_ frame: ARFrame, now: TimeInterval) {
        guard let detector else { return }
        detecting = true
        lastDetection = now

        let pixels = frame.capturedImage
        let depth = frame.smoothedSceneDepth ?? frame.sceneDepth
        let depthMap = depth?.depthMap
        let confidenceMap = depth?.confidenceMap
        let camera = frame.camera
        let kind = self.kind
        let floorY = space.floorHeight
        let previous = kind.measuresMotion ? previousPixels : nil
        previousPixels = kind.measuresMotion ? pixels : nil

        detectQueue.async { [weak self] in
            var sightings: [Sighting] = []

            if kind == .crosswalk {
                if let floorY {
                    sightings = CrosswalkDetector.detect(pixels, camera: camera, floorY: floorY)
                        .map { Sighting(place: .point($0), occupied: false) }
                }
            } else {
                let detections = detector.detect(pixels)
                var liftHints: [CGRect] = []
                var handles: [CGRect] = []
                if kind == .elevator, detections.contains(where: { kind.labels.contains($0.label) && $0.confidence >= kind.minConfidence }) {
                    liftHints = LiftPanel.liftHints(pixels)
                    handles = detections.filter { $0.label == "door handle" && $0.confidence >= 0.3 }.map(\.box)
                }
                let people = detections
                    .filter { ObjectKind.personLabels.contains($0.label) && $0.confidence >= 0.4 }
                    .map(\.box)

                for d in detections where kind.labels.contains(d.label) && d.confidence >= kind.minConfidence {
                    let native = Geometry.nativeRect(fromUpright: d.box)
                    let center = CGPoint(x: native.midX, y: native.midY)
                    let occupied = kind == .seat && people.contains { Geometry.coverage(of: d.box, by: $0) > 0.3 }
                    var sighting: Sighting
                    if let depthMap, let z = Geometry.sampleDepth(depthMap, confidence: confidenceMap, in: native) {
                        sighting = Sighting(place: .point(Geometry.worldPoint(center, depth: z, camera: camera)), occupied: occupied)
                    } else {
                        let ray = Geometry.ray(center, camera: camera)
                        sighting = Sighting(place: .ray(origin: ray.origin, direction: ray.direction), occupied: occupied)
                    }
                    if let previous {
                        sighting.motion = StepMotion.verticalMotion(previous: previous, current: pixels, uprightBox: d.box)
                    }
                    if kind == .elevator {
                        let hasHandle = handles.contains { d.box.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                        let around = d.box.insetBy(dx: -d.box.width * 0.6, dy: -d.box.height * 0.3)
                        let hinted = liftHints.contains { around.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                        sighting.liftEvidence = !hasHandle && hinted
                    }
                    sightings.append(sighting)
                }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.detecting = false
                if self.phase != .idle, self.kind == kind {
                    self.ingest(sightings, now: now)
                }
            }
        }
    }

    private func resolve(_ place: Sighting.Place) -> simd_float3? {
        switch place {
        case .point(let p):
            return p
        case .ray(let origin, let direction):
            let query = ARRaycastQuery(origin: origin, direction: direction, allowing: .estimatedPlane, alignment: .any)
            guard let hit = session.raycast(query).first else { return nil }
            let c = hit.worldTransform.columns.3
            return simd_float3(c.x, c.y, c.z)
        }
    }

    private func ingest(_ sightings: [Sighting], now: TimeInterval) {
        let cameraPosition = latestCamera.map { simd_float3($0.transform.columns.3.x, $0.transform.columns.3.y, $0.transform.columns.3.z) }
        let floorY = space.floorHeight
        for sighting in sightings {
            guard let p = resolve(sighting.place) else { continue }
            if let cameraPosition, Geometry.horizontalDistance(p, cameraPosition) > maxRange { continue }

            let nearest = candidates.indices
                .map { ($0, Geometry.horizontalDistance(candidates[$0].position, p)) }
                .filter { $0.1 < kind.mergeRadius }
                .min { $0.1 < $1.1 }

            if let match = nearest {
                let i = match.0
                var c = candidates[i]
                c.position = simd_mix(c.position, p, simd_float3(repeating: 0.3))
                c.hits += 1
                c.occupiedScore = c.occupiedScore * 0.6 + (sighting.occupied ? 0.4 : 0)
                c.lastSeen = now
                record(sighting, at: p, floorY: floorY, in: &c)
                candidates[i] = c
            } else {
                var c = Candidate(position: p, hits: 1, occupiedScore: sighting.occupied ? 1 : 0, lastSeen: now)
                record(sighting, at: p, floorY: floorY, in: &c)
                candidates.append(c)
            }
        }
    }

    private func record(_ sighting: Sighting, at p: simd_float3, floorY: Float?, in c: inout Candidate) {
        if let floorY {
            c.heightSum += p.y - floorY
            c.heightCount += 1
        }
        if let evidence = sighting.liftEvidence {
            let value: Float = evidence ? 1 : 0
            c.liftScore = c.liftSamples == 0 ? value : c.liftScore * 0.7 + value * 0.3
            c.liftSamples += 1
        }
        if let motion = sighting.motion {
            c.motion = c.motionCount == 0 ? motion : c.motion * 0.7 + motion * 0.3
            c.motionCount += 1
        }
    }

    // MARK: - Search

    private var available: [Candidate] {
        candidates.filter { c in
            guard c.confirmed, !c.occupied, !skipped.contains(c.id) else { return false }
            switch kind {
            case .escalator: return c.moving
            case .stairs: return !c.moving
            case .elevator: return c.looksLikeLift
            default: return true
            }
        }
    }

    /// "trap naar beneden", "roltrap naar boven, beweegt van je weg", or just "deur".
    private func describe(_ c: Candidate) -> String {
        var text = kind.singular
        if kind == .stairs || kind == .escalator, let h = c.meanHeight {
            if h > 0.15 { text += " naar boven" } else if h < -0.15 { text += " naar beneden" }
        }
        if kind == .escalator {
            text += c.motion > 0 ? ", beweegt van je weg" : ", komt naar je toe"
        }
        return text
    }

    private func capitalizedFirst(_ s: String) -> String {
        s.prefix(1).uppercased() + s.dropFirst()
    }

    private func arrivalMessage(_ c: Candidate) -> String {
        switch kind {
        case .stairs:
            if let h = c.meanHeight, h < -0.15 {
                return "Opgelet: trap naar beneden, ongeveer 1 meter voor je. Zoek de eerste trede met je stok."
            }
            return "\(capitalizedFirst(describe(c))), ongeveer 1 meter voor je. Zoek de eerste trede met je stok."
        case .escalator:
            return "\(capitalizedFirst(describe(c))), ongeveer 1 meter voor je. Zoek de leuning."
        case .crosswalk:
            return "Zebrapad ongeveer 1 meter voor je. Luister zelf naar het verkeer."
        case .elevator:
            return "Lift ongeveer 1 meter voor je. De knop zit meestal naast de deur. Zeg liftknoppen om ze te laten voorlezen."
        default:
            return "\(kind.capitalized) recht voor je, op armlengte."
        }
    }

    private var currentTarget: Candidate? {
        candidates.first { $0.id == targetID }
    }

    private func evaluateSearch(now: TimeInterval) {
        let start = searchStart ?? now
        if !available.isEmpty {
            if firstConfirmedAt == nil { firstConfirmedAt = now }
            // Wait briefly so several objects can be counted before choosing.
            if let first = firstConfirmedAt, now - first >= gatherTime, selectTarget(announcePrefix: nil) {
                phase = .guiding
            }
            return
        }
        if kind == .seat, !saidOnlyOccupied, now - start > 4,
           candidates.contains(where: { $0.confirmed && $0.occupied }) {
            saidOnlyOccupied = true
            announce("Ik zie alleen bezette zitplaatsen. Ik zoek verder.")
        }
        if now - start > searchTimeout {
            finish()
            announce("Geen \(kind.singular) gevonden.", interrupt: true)
        }
    }

    /// Picks the nearest available candidate. With a prefix, announces it as "<prefix>, 3 meter, links";
    /// without, announces how many were found.
    @discardableResult
    private func selectTarget(announcePrefix: String?) -> Bool {
        guard let camera = latestCamera else { return false }
        let ranked = available
            .map { ($0, Geometry.relative($0.position, from: camera.transform)) }
            .sorted { $0.1.distance < $1.1.distance }
        guard let best = ranked.first else { return false }
        let target = best.0
        let r = best.1

        targetID = target.id
        let where_ = "\(Phrases.distance(r.distance)), \(Phrases.direction(r.angle))"
        var text: String
        if let announcePrefix {
            text = "\(announcePrefix), \(where_)."
        } else if ranked.count == 1 {
            text = "\(capitalizedFirst(describe(target))) gevonden, \(where_)."
        } else {
            text = "\(ranked.count) \(kind.plural) gevonden. Dichtstbijzijnde: \(describe(target)), \(where_)."
        }
        if kind == .seat, announcePrefix == nil {
            let occupied = candidates.filter { $0.confirmed && $0.occupied }.count
            if occupied == 1 { text += " 1 is bezet." }
            if occupied > 1 { text += " \(occupied) zijn bezet." }
        }
        announce(text, interrupt: true)

        let bucket = Phrases.bucket(r.angle)
        stableBucket = bucket
        pendingBucket = bucket
        pendingSince = latestTime
        lastSpokenDistance = r.distance
        lastSpokenAt = latestTime
        return true
    }

    // MARK: - Guidance

    private func updateGuidance(camera: ARCamera, now: TimeInterval) {
        guard let target = currentTarget else { return }

        if kind == .seat, target.occupied {
            skipped.insert(target.id)
            if !selectTarget(announcePrefix: "Die zitplaats is nu bezet. Volgende zitplaats") {
                phase = .searching
                searchStart = now
                firstConfirmedAt = nil
                announce("Die zitplaats is nu bezet. Ik zoek verder.", interrupt: true)
            }
            return
        }

        let r = Geometry.relative(target.position, from: camera.transform)
        if r.distance < kind.arrivalDistance, abs(r.angle) < arrivalAngle {
            let message = arrivalMessage(target)
            finish()
            announce(message, interrupt: true)
            return
        }
        speakGuidance(r, now: now)
    }

    /// Says distance and direction when the direction changes, the distance has changed
    /// by a step, or it has been quiet for a while.
    private func speakGuidance(_ r: (distance: Float, angle: Float), now: TimeInterval) {
        guard now >= quietUntil else { return }
        let bucket = Phrases.bucket(r.angle)
        if bucket != pendingBucket {
            pendingBucket = bucket
            pendingSince = now
        }
        let turned = pendingBucket != stableBucket && now - pendingSince >= 0.6
        let step: Float = r.distance > 4 ? 2 : 1
        let moved = abs(lastSpokenDistance - r.distance) >= step
        let quiet = now - lastSpokenAt >= NaviSettings.shared.guidanceInterval

        guard turned || moved || quiet else { return }
        if !turned, speaker.isSpeaking { return }

        stableBucket = pendingBucket
        lastSpokenDistance = r.distance
        lastSpokenAt = now
        say("\(Phrases.distance(r.distance)), \(Phrases.direction(r.angle)).", interrupt: turned)
    }

    private func resetGuidanceSpeech(angle: Float, distance: Float) {
        let bucket = Phrases.bucket(angle)
        stableBucket = bucket
        pendingBucket = bucket
        pendingSince = latestTime
        lastSpokenDistance = distance
        lastSpokenAt = latestTime
    }

    // MARK: - Detour

    private func cameraHeading(_ camera: ARCamera) -> simd_float3 {
        let c = camera.transform.columns.2
        let forward = simd_float3(-c.x, 0, -c.z)
        return simd_length(forward) > 0.1 ? simd_normalize(forward) : simd_float3(0, 0, -1)
    }

    private func updateDetour(camera: ARCamera, now: TimeInterval, tracking: Bool) {
        guard var current = detour else { return }
        let position = simd_float3(camera.transform.columns.3.x, camera.transform.columns.3.y, camera.transform.columns.3.z)

        guard let waypoint = current.waypoint else {
            // Planning: wait for tracking and, from idle, for the map to fill.
            if current.requestedAt == nil { current.requestedAt = now }
            let wait: TimeInterval = current.previous == .idle && current.legs == 0 ? 1.5 : 0.3
            guard tracking, !current.planning, let asked = current.requestedAt, now - asked >= wait else {
                detour = current
                return
            }
            if simd_length(current.heading) < 0.5 {
                if current.previous == .guiding, let target = currentTarget {
                    let v = target.position - position
                    current.heading = simd_length(simd_float2(v.x, v.z)) > 0.1 ? simd_normalize(simd_float3(v.x, 0, v.z)) : cameraHeading(camera)
                } else {
                    current.heading = cameraHeading(camera)
                }
            }
            current.planning = true
            detour = current
            let heading = current.heading
            space.plan(from: position, heading: heading) { [weak self] plan in
                self?.handle(plan)
            }
            return
        }

        let r = Geometry.relative(waypoint, from: camera.transform)
        if r.distance < 0.4 {
            // Leg done: look again from here.
            current.waypoint = nil
            current.requestedAt = now
            detour = current
            return
        }
        speakGuidance(r, now: now)
    }

    private func handle(_ plan: SpaceMap.Plan) {
        guard phase == .detour, var current = detour, let camera = latestCamera else { return }
        current.planning = false
        let heading = current.heading
        let position = simd_float3(camera.transform.columns.3.x, camera.transform.columns.3.y, camera.transform.columns.3.z)
        let wanted = Geometry.relative(position + heading * 3, from: camera.transform)

        switch plan {
        case .clearAhead:
            let lead = current.legs == 0 ? "De weg lijkt vrij" : "Omweg klaar"
            endDetour(current, saying: "\(lead). Je richting is \(Phrases.direction(wanted.angle)).")
        case .blocked:
            let text = current.legs == 0
                ? "Ik zie geen vrije doorgang. Kijk rustig rond en vraag het opnieuw."
                : "Ik zie hier geen vrije doorgang meer. Kijk rustig rond en vraag het opnieuw."
            endDetour(current, saying: text)
        case .detour(_, let waypoint, let distance):
            guard current.legs < 4 else {
                endDetour(current, saying: "Ik vind geen goede omweg. Gebruik je stok en vraag het straks opnieuw.")
                return
            }
            current.legs += 1
            current.waypoint = waypoint
            detour = current
            let r = Geometry.relative(waypoint, from: camera.transform)
            announce("Omweg: \(Phrases.direction(r.angle)), \(Phrases.distance(distance)).", interrupt: true)
            resetGuidanceSpeech(angle: r.angle, distance: r.distance)
        }
    }

    private func endDetour(_ current: Detour, saying text: String) {
        detour = nil
        switch current.previous {
        case .guiding where currentTarget != nil:
            phase = .guiding
            if let target = currentTarget, let camera = latestCamera {
                let r = Geometry.relative(target.position, from: camera.transform)
                announce("\(text) \(capitalizedFirst(describe(target))), \(Phrases.distance(r.distance)), \(Phrases.direction(r.angle)).", interrupt: true)
                resetGuidanceSpeech(angle: r.angle, distance: r.distance)
                return
            }
        case .searching:
            phase = .searching
            searchStart = latestTime
            firstConfirmedAt = nil
        default:
            finish()
        }
        announce(text, interrupt: true)
    }

    // MARK: - Signs

    private func startReading(_ frame: ARFrame) {
        reading = true
        readRequested = false
        let pixels = frame.capturedImage
        let depth = frame.smoothedSceneDepth ?? frame.sceneDepth
        let depthMap = depth?.depthMap
        let confidence = depth?.confidenceMap
        let camera = frame.camera

        if readsLiftButtons {
            readsLiftButtons = false
            readQueue.async { [weak self] in
                let reading = LiftPanel.read(pixels, findFinger: false)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.reading = false
                    self.announce(LiftPanel.describe(reading.buttons), interrupt: true)
                    if self.phase == .reading { self.finish() }
                }
            }
            return
        }
        readQueue.async { [weak self] in
            let signs = SignReader.read(pixels, depthMap: depthMap, confidence: confidence, camera: camera)
            DispatchQueue.main.async {
                self?.reading = false
                self?.speak(signs, camera: camera)
            }
        }
    }

    private func speak(_ signs: [SignText], camera: ARCamera) {
        let text: String
        if signs.isEmpty {
            text = "Ik zie geen tekst. Richt je borst naar het bordje en vraag het opnieuw."
        } else {
            text = signs.prefix(3).map { (sign: SignText) -> String in
                let arrows = sign.arrows.isEmpty ? "" : ", pijl " + sign.arrows.joined(separator: " en pijl ")
                return "Bordje \(place(of: sign, camera: camera)): \(String(sign.text.prefix(200)))\(arrows)."
            }.joined(separator: " ")
        }
        announce(text, interrupt: true)
        // Roughly how long that takes to say, so guidance does not cut it off.
        quietUntil = latestTime + Double(text.count) * 0.07
        if phase == .reading { finish() }
    }

    private func place(of sign: SignText, camera: ARCamera) -> String {
        let height = sign.box.midY < 0.25 ? ", hoog" : ""
        if let position = sign.position {
            let r = Geometry.relative(position, from: camera.transform)
            return "\(Phrases.distance(r.distance)), \(Phrases.direction(r.angle))\(height)"
        }
        let side = sign.box.midX < 0.35 ? "links" : sign.box.midX > 0.65 ? "rechts" : "voor je"
        return "\(side)\(height)"
    }

    // MARK: - Lift buttons

    private func updateButton(_ frame: ARFrame, now: TimeInterval) {
        if buttonStart == nil { buttonStart = now }
        guard !buttonBusy, now - lastButtonRun >= 0.3 else { return }
        buttonBusy = true
        lastButtonRun = now
        let pixels = frame.capturedImage
        let floor = buttonFloor
        readQueue.async { [weak self] in
            let reading = LiftPanel.read(pixels, findFinger: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.buttonBusy = false
                guard self.phase == .button, self.buttonFloor == floor else { return }
                self.handleButton(reading, now: now)
            }
        }
    }

    private func handleButton(_ reading: LiftPanel.Reading, now: TimeInterval) {
        let name = "knop \(LiftPanel.spoken(buttonFloor))"
        guard let button = reading.buttons.first(where: { $0.floor == buttonFloor }) else {
            let elapsed = now - (buttonStart ?? now)
            if elapsed > 40 {
                finish()
                announce("Ik heb \(name) niet gevonden.", interrupt: true)
            } else if elapsed > 8, !saidButtonMissing {
                saidButtonMissing = true
                announce("Ik zie \(name) nog niet. Ga dichter bij het paneel staan.", interrupt: true)
            }
            return
        }

        guard let finger = reading.fingertip else {
            if now - lastButtonSpeech >= 3 {
                lastButtonSpeech = now
                announce("\(name.prefix(1).uppercased() + name.dropFirst()) zit \(LiftPanel.region(of: button.box)). Breng je wijsvinger naar het paneel.")
            }
            return
        }

        guard let move = LiftPanel.instruction(finger: finger, button: button.box) else {
            finish()
            announce("Je vinger staat op \(name). Druk.", interrupt: true)
            return
        }
        guard now - lastButtonSpeech >= 1, !speaker.isSpeaking else { return }
        lastButtonSpeech = now
        say(move, interrupt: false)
    }

    // MARK: - Speech

    /// Speaks and shows the text as the status line.
    private func announce(_ text: String, interrupt: Bool = false) {
        incidents.record(text)
        status = text
        speaker.say(text, interrupt: interrupt)
    }

    /// Speaks a guidance update; the status line shows it too, without VoiceOver re-reading it.
    private func say(_ text: String, interrupt: Bool) {
        incidents.record(text)
        status = text
        speaker.say(text, interrupt: interrupt)
    }
}
