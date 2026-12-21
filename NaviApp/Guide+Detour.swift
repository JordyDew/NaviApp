import ARKit
import UIKit
import simd

/// Walking around an obstacle with the free-space map.
extension Guide {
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
        if startCameraIfIdle() {
            previous = .idle
            announce("Even kijken. Blijf staan en kijk rustig rond.", interrupt: true)
        } else {
            announce("Even kijken.", interrupt: true)
        }
        detour = Detour(heading: simd_float3(0, 0, 0), previous: previous)
        phase = .detour
    }

    // MARK: - Detour

    func cameraHeading(_ camera: ARCamera) -> simd_float3 {
        let c = camera.transform.columns.2
        let forward = simd_float3(-c.x, 0, -c.z)
        return simd_length(forward) > 0.1 ? simd_normalize(forward) : simd_float3(0, 0, -1)
    }

    func updateDetour(camera: ARCamera, now: TimeInterval, tracking: Bool) {
        guard var current = detour else { return }
        let position = camera.transform.position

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

    func handle(_ plan: SpaceMap.Plan) {
        guard phase == .detour, var current = detour, let camera = latestCamera else { return }
        current.planning = false
        let heading = current.heading
        let position = camera.transform.position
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

    func endDetour(_ current: Detour, saying text: String) {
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
}
