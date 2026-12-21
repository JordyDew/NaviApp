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
struct Sighting {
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
    struct Detour {
        var heading: simd_float3       // the direction the wearer wants to go
        var previous: Phase            // what to return to afterwards
        var waypoint: simd_float3?     // nil while planning
        var requestedAt: TimeInterval?
        var legs = 0
        var planning = false
    }

    @Published var phase: Phase = .idle
    @Published var status = "Klaar. Kies wat je zoekt."
    @Published var kind: ObjectKind = .door
    /// The obstacle watch stays on between searches until it is switched off.
    @Published var watchMode = false
    /// Navi mode: looks around continuously, reports by itself and listens for "Navi ...".
    @Published var naviMode = false
    /// Head-height warnings while searching or guiding (always on in watch mode).
    @Published var headWarnings = UserDefaults.standard.object(forKey: "headWarnings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headWarnings, forKey: "headWarnings") }
    }

    // Tuning
    let detectionInterval: TimeInterval = 0.25
    let searchTimeout: TimeInterval = 25
    let gatherTime: TimeInterval = 0.75
    let arrivalAngle: Float = 35
    let maxRange: Float = 15

    let session = ARSession()
    let speaker = Speaker()
    let detector = Detector()
    let detectQueue = DispatchQueue(label: "naviapp.detect", qos: .userInitiated)
    let earcons = EarconPlayer()
    lazy var obstacles = ObstacleWatcher(earcons: earcons)
    lazy var patrol = Patrol(detector: detector, queue: detectQueue)
    let listener = VoiceCommandListener()
    let incidents = IncidentLog()
    var lastBatteryCheck: TimeInterval = 0
    var warnedBattery = false
    var describeRequested = false
    var describeAskedAt: TimeInterval?
    var describing = false
    var incidentRequested = false
    // Lift panel: naming the button under the finger
    var panelDescribed = false
    var lastPanelFloor: Int?
    var lastFingerSeen: TimeInterval = 0
    let space = SpaceMap()
    let readQueue = DispatchQueue(label: "naviapp.read", qos: .userInitiated)

    var detour: Detour?
    var readRequestedAt: TimeInterval?
    var readRequested = false
    var readsLiftButtons = false
    var reading = false

    // Lift button guidance
    var buttonFloor = 0
    var buttonStart: TimeInterval?
    var buttonBusy = false
    var lastButtonRun: TimeInterval = 0
    var lastButtonSpeech: TimeInterval = 0
    var saidButtonMissing = false
    /// Guidance stays quiet until then, so a sign being read out is not cut off.
    var quietUntil: TimeInterval = 0

    var candidates: [Candidate] = []
    var targetID: UUID?
    var skipped: Set<UUID> = []
    var searchStart: TimeInterval?
    var firstConfirmedAt: TimeInterval?
    var saidOnlyOccupied = false
    var detecting = false
    var lastDetection: TimeInterval = 0
    var latestCamera: ARCamera?
    var latestTime: TimeInterval = 0
    /// The previous detection frame, to measure escalator motion.
    var previousPixels: CVPixelBuffer?

    // Guidance speech state
    var stableBucket = 0
    var pendingBucket = 0
    var pendingSince: TimeInterval = 0
    var lastSpokenDistance: Float = 0
    var lastSpokenAt: TimeInterval = 0
    var limitedSince: TimeInterval?
    var warnedTracking = false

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
        listener.onNothingHeard = { [weak self] in
            self?.announce("Ik hoorde niets.", interrupt: true)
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
        startCameraIfIdle()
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
            startCameraIfIdle(as: .watching)
            UIApplication.shared.isIdleTimerDisabled = true
            announce("Obstakelwacht aan. Ik piep bij obstakels op hoofdhoogte.", interrupt: true)
        } else {
            if naviMode { setNaviMode(false); return }
            watchMode = false
            if phase == .watching { finish() }
            announce("Obstakelwacht uit.", interrupt: true)
        }
    }

    func toggleWatchMode() { setWatchMode(!watchMode) }

    // MARK: - Session

    /// Turns the camera on if it is off, entering `newPhase`. Returns true if it was off.
    @discardableResult
    func startCameraIfIdle(as newPhase: Phase? = nil) -> Bool {
        guard phase == .idle else { return false }
        runSession()
        if let newPhase { phase = newPhase }
        UIApplication.shared.isIdleTimerDisabled = true
        return true
    }

    func runSession() {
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
    func finish() {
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

        space.process(frame, floorHint: floorPlaneHeight(frame))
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

    /// Height of the floor plane ARKit has recognized under the wearer, if any.
    func floorPlaneHeight(_ frame: ARFrame) -> Float? {
        let cameraY = frame.camera.transform.position.y
        return frame.anchors
            .compactMap { $0 as? ARPlaneAnchor }
            .filter { $0.classification == .floor }
            .map { $0.transform.position.y }
            .filter { cameraY - $0 > 0.6 && cameraY - $0 < 2.0 }
            .max()
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        watchMode = false
        finish()
        announce("De camera werkt niet: \(error.localizedDescription)", interrupt: true)
    }

    /// Returns true while tracking is normal; warns once if it stays degraded during guidance.
    func checkTracking(_ camera: ARCamera, now: TimeInterval) -> Bool {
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

    // MARK: - Speech

    /// Speaks and shows the text as the status line.
    func announce(_ text: String, interrupt: Bool = false) {
        incidents.record(text)
        status = text
        speaker.say(text, interrupt: interrupt)
    }

    /// Example sentence for the tutorial: spoken in Navi's voice, not logged or shown.
    func demoSay(_ text: String) {
        speaker.say(text, interrupt: true)
    }

    /// Example sound for the tutorial. `pan`: -1 left ... 1 right.
    func demoSound(_ earcon: Earcon, pan: Float = 0) {
        earcons.play(earcon, pan: pan)
    }

    /// Speaks a guidance update; the status line shows it too, without VoiceOver re-reading it.
    func say(_ text: String, interrupt: Bool) {
        incidents.record(text)
        status = text
        speaker.say(text, interrupt: interrupt)
    }
}
