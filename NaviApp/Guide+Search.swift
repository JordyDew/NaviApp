import ARKit
import UIKit
import simd

/// Finding objects: detection, placing them in the world, choosing one and guiding to it.
extension Guide {
    // MARK: - Detection

    func startDetection(_ frame: ARFrame, now: TimeInterval) {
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
                    sightings = CrosswalkDetector.detect(pixels, camera: camera, floorY: floorY, depthMap: depthMap)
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
                        sighting.liftEvidence = LiftPanel.isLiftDoor(d.box, handles: handles, hints: liftHints)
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

    func resolve(_ place: Sighting.Place) -> simd_float3? {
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

    func ingest(_ sightings: [Sighting], now: TimeInterval) {
        let cameraPosition = latestCamera?.transform.position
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

    func record(_ sighting: Sighting, at p: simd_float3, floorY: Float?, in c: inout Candidate) {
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

    var available: [Candidate] {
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
    func describe(_ c: Candidate) -> String {
        var text = kind.singular
        if kind == .stairs || kind == .escalator, let h = c.meanHeight {
            if h > 0.15 { text += " naar boven" } else if h < -0.15 { text += " naar beneden" }
        }
        if kind == .escalator {
            text += c.motion > 0 ? ", beweegt van je weg" : ", komt naar je toe"
        }
        return text
    }

    func capitalizedFirst(_ s: String) -> String {
        s.prefix(1).uppercased() + s.dropFirst()
    }

    func arrivalMessage(_ c: Candidate) -> String {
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

    var currentTarget: Candidate? {
        candidates.first { $0.id == targetID }
    }

    func evaluateSearch(now: TimeInterval) {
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
    func selectTarget(announcePrefix: String?) -> Bool {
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

    func updateGuidance(camera: ARCamera, now: TimeInterval) {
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
    func speakGuidance(_ r: (distance: Float, angle: Float), now: TimeInterval) {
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

    func resetGuidanceSpeech(angle: Float, distance: Float) {
        let bucket = Phrases.bucket(angle)
        stableBucket = bucket
        pendingBucket = bucket
        pendingSince = latestTime
        lastSpokenDistance = distance
        lastSpokenAt = latestTime
    }
}
