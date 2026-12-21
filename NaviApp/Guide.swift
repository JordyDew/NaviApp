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

    var confirmed: Bool { hits >= 2 }
    var occupied: Bool { occupiedScore > 0.5 }
}

/// A sighting from one camera frame, before it is placed in the world.
private struct Sighting {
    enum Place {
        case point(simd_float3)
        case ray(origin: simd_float3, direction: simd_float3)
    }
    let place: Place
    let occupied: Bool
}

/// Finds an object with the camera and guides the wearer to it by speech.
/// All state lives on the main thread; detection runs on `detectQueue`.
final class Guide: NSObject, ObservableObject, ARSessionDelegate {
    static let shared = Guide()

    /// `watching`: the camera runs only for head-height obstacle warnings.
    enum Phase { case idle, watching, searching, guiding }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = "Klaar. Kies wat je zoekt."
    @Published private(set) var kind: ObjectKind = .door
    /// The obstacle watch stays on between searches until it is switched off.
    @Published private(set) var watchMode = false
    /// Head-height warnings while searching or guiding (always on in watch mode).
    @Published var headWarnings = UserDefaults.standard.object(forKey: "headWarnings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(headWarnings, forKey: "headWarnings") }
    }

    // Tuning
    private let detectionInterval: TimeInterval = 0.25
    private let searchTimeout: TimeInterval = 25
    private let gatherTime: TimeInterval = 0.75
    private let arrivalDistance: Float = 0.9
    private let arrivalAngle: Float = 35
    private let maxRange: Float = 15

    private let session = ARSession()
    private let speaker = Speaker()
    private let detector = Detector()
    private let detectQueue = DispatchQueue(label: "naviapp.detect", qos: .userInitiated)
    private let obstacles = HeadObstacleWatcher()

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
            say("\(kind.capitalized), \(Phrases.distance(r.distance)), \(Phrases.direction(r.angle)).", interrupt: true)
            lastSpokenDistance = r.distance
            lastSpokenAt = latestTime
        } else {
            speaker.say(status, interrupt: true)
        }
    }

    /// Stops a search; with the obstacle watch on and no search running, stops the watch.
    func stop() {
        if watchMode, phase == .searching || phase == .guiding {
            finish()
            announce("Zoeken gestopt. Obstakelwacht blijft aan.", interrupt: true)
        } else {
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
            watchMode = false
            if phase == .watching { finish() }
            announce("Obstakelwacht uit.", interrupt: true)
        }
    }

    func toggleWatchMode() { setWatchMode(!watchMode) }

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
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Ends a search. The session keeps running in watch mode.
    private func finish() {
        targetID = nil
        if watchMode {
            phase = .watching
            return
        }
        session.pause()
        obstacles.reset()
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard phase != .idle else { return }
        let now = frame.timestamp
        latestCamera = frame.camera
        latestTime = now
        if searchStart == nil { searchStart = now }

        if phase == .watching || headWarnings {
            obstacles.process(frame)
        }

        let tracking = checkTracking(frame.camera, now: now)
        let looking = phase == .searching || phase == .guiding
        if looking, tracking, !detecting, now - lastDetection >= detectionInterval {
            startDetection(frame, now: now)
        }

        switch phase {
        case .searching: evaluateSearch(now: now)
        case .guiding: updateGuidance(camera: frame.camera, now: now)
        case .idle, .watching: break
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
        if phase == .guiding, !warnedTracking, let since = limitedSince, now - since > 2 {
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

        detectQueue.async { [weak self] in
            let detections = detector.detect(pixels)
            let people = detections
                .filter { ObjectKind.personLabels.contains($0.label) && $0.confidence >= 0.4 }
                .map(\.box)

            var sightings: [Sighting] = []
            for d in detections where kind.labels.contains(d.label) && d.confidence >= kind.minConfidence {
                let native = Geometry.nativeRect(fromUpright: d.box)
                let center = CGPoint(x: native.midX, y: native.midY)
                let occupied = kind == .seat && people.contains { Geometry.coverage(of: d.box, by: $0) > 0.3 }
                if let depthMap, let z = Geometry.sampleDepth(depthMap, confidence: confidenceMap, in: native) {
                    sightings.append(Sighting(place: .point(Geometry.worldPoint(center, depth: z, camera: camera)), occupied: occupied))
                } else {
                    let ray = Geometry.ray(center, camera: camera)
                    sightings.append(Sighting(place: .ray(origin: ray.origin, direction: ray.direction), occupied: occupied))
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
                candidates[i] = c
            } else {
                candidates.append(Candidate(position: p, hits: 1, occupiedScore: sighting.occupied ? 1 : 0, lastSeen: now))
            }
        }
    }

    // MARK: - Search

    private var available: [Candidate] {
        candidates.filter { $0.confirmed && !$0.occupied && !skipped.contains($0.id) }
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
            text = "\(kind.capitalized) gevonden, \(where_)."
        } else {
            text = "\(ranked.count) \(kind.plural) gevonden. Dichtstbijzijnde \(where_)."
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
        if r.distance < arrivalDistance, abs(r.angle) < arrivalAngle {
            finish()
            announce("\(kind.capitalized) recht voor je, op armlengte.", interrupt: true)
            return
        }

        let bucket = Phrases.bucket(r.angle)
        if bucket != pendingBucket {
            pendingBucket = bucket
            pendingSince = now
        }
        let turned = pendingBucket != stableBucket && now - pendingSince >= 0.6
        let step: Float = r.distance > 4 ? 2 : 1
        let moved = abs(lastSpokenDistance - r.distance) >= step
        let quiet = now - lastSpokenAt >= 6

        guard turned || moved || quiet else { return }
        if !turned, speaker.isSpeaking { return }

        stableBucket = pendingBucket
        lastSpokenDistance = r.distance
        lastSpokenAt = now
        say("\(Phrases.distance(r.distance)), \(Phrases.direction(r.angle)).", interrupt: turned)
    }

    // MARK: - Speech

    /// Speaks and shows the text as the status line.
    private func announce(_ text: String, interrupt: Bool = false) {
        status = text
        speaker.say(text, interrupt: interrupt)
    }

    /// Speaks a guidance update; the status line shows it too, without VoiceOver re-reading it.
    private func say(_ text: String, interrupt: Bool) {
        status = text
        speaker.say(text, interrupt: interrupt)
    }
}
