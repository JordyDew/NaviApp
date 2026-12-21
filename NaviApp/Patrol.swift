import ARKit
import simd

/// Navi mode's continuous look-around: notices stairs, crosswalks and lifts by itself and
/// reports each one once, without being asked.
final class Patrol {
    enum Kind: Hashable {
        case stairs
        case crosswalk
        case lift
    }

    struct Item {
        let kind: Kind
        let position: simd_float3
        /// Height above the floor (stairs: up or down), if known.
        let height: Float?
        /// Seen only with low confidence: report as "mogelijk".
        let doubtful: Bool
    }

    /// Called on the main thread when something new is confirmed.
    var onItem: ((Item) -> Void)?

    private struct Seen {
        let kind: Kind
        var position: simd_float3
        var hits: Int
        var bestConfidence: Float
        var heightSum: Float = 0
        var heightCount: Float = 0
        var lastSeen: TimeInterval
        var announced = false
    }

    private struct Sighting {
        let kind: Kind
        let position: simd_float3
        let confidence: Float
    }

    private let detector: Detector?
    private let queue: DispatchQueue
    private var seen: [Seen] = []
    private var busy = false
    private var lastRun: TimeInterval = 0
    private var lastCrosswalkRun: TimeInterval = 0
    private var lastLiftRun: TimeInterval = 0

    /// Stairs below this model confidence are not reported at all.
    private static let minimumStairsConfidence: Float = 0.25
    /// Below this, stairs are reported as "mogelijk".
    private static let sureStairsConfidence: Float = 0.45

    init(detector: Detector?, queue: DispatchQueue) {
        self.detector = detector
        self.queue = queue
    }

    func reset() {
        seen = []
    }

    /// Call for every AR frame on the main thread while Navi mode looks around.
    func process(_ frame: ARFrame, floorY: Float?) {
        let now = frame.timestamp
        let settings = NaviSettings.shared
        let interval: TimeInterval = settings.saverMode ? 1.2 : 0.4
        guard !busy, now - lastRun >= interval, case .normal = frame.camera.trackingState else { return }

        let wantStairs = settings.announceStairs
        let wantLifts = settings.announceLifts && !settings.saverMode && now - lastLiftRun >= 2
        let wantCrosswalk = settings.announceCrosswalks && floorY != nil && now - lastCrosswalkRun >= (settings.saverMode ? 3 : 1)
        guard wantStairs || wantLifts || wantCrosswalk else { return }

        busy = true
        lastRun = now
        if wantLifts { lastLiftRun = now }
        if wantCrosswalk { lastCrosswalkRun = now }

        let pixels = frame.capturedImage
        let depth = frame.smoothedSceneDepth ?? frame.sceneDepth
        let depthMap = depth?.depthMap
        let confidence = depth?.confidenceMap
        let camera = frame.camera
        let detector = self.detector

        queue.async { [weak self] in
            var sightings: [Sighting] = []

            if wantStairs || wantLifts, let detector {
                let detections = detector.detect(pixels)
                var hints: [CGRect] = []
                var handles: [CGRect] = []
                if wantLifts, detections.contains(where: { $0.label == "door" && $0.confidence >= 0.35 }) {
                    hints = LiftPanel.liftHints(pixels)
                    handles = detections.filter { $0.label == "door handle" && $0.confidence >= 0.3 }.map(\.box)
                }
                for d in detections {
                    let isStairs = wantStairs && d.label == "stairs" && d.confidence >= Patrol.minimumStairsConfidence
                    var isLift = false
                    if wantLifts, d.label == "door", d.confidence >= 0.35 {
                        let hasHandle = handles.contains { d.box.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                        let around = d.box.insetBy(dx: -d.box.width * 0.6, dy: -d.box.height * 0.3)
                        isLift = !hasHandle && hints.contains { around.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                    }
                    guard isStairs || isLift, let depthMap else { continue }
                    let native = Geometry.nativeRect(fromUpright: d.box)
                    guard let z = Geometry.sampleDepth(depthMap, confidence: confidence, in: native) else { continue }
                    let p = Geometry.worldPoint(CGPoint(x: native.midX, y: native.midY), depth: z, camera: camera)
                    sightings.append(Sighting(kind: isStairs ? .stairs : .lift, position: p, confidence: d.confidence))
                }
            }

            if wantCrosswalk, let floorY {
                for p in CrosswalkDetector.detect(pixels, camera: camera, floorY: floorY) {
                    sightings.append(Sighting(kind: .crosswalk, position: p, confidence: 1))
                }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.ingest(sightings, floorY: floorY, now: now)
            }
        }
    }

    private func ingest(_ sightings: [Sighting], floorY: Float?, now: TimeInterval) {
        // Forget what has not been seen for two minutes, so it is reported again on return.
        seen.removeAll { now - $0.lastSeen > 120 }

        for s in sightings {
            let radius: Float = s.kind == .crosswalk ? 1.5 : 1.0
            if let i = seen.firstIndex(where: { $0.kind == s.kind && Geometry.horizontalDistance($0.position, s.position) < radius }) {
                seen[i].position = simd_mix(seen[i].position, s.position, simd_float3(repeating: 0.3))
                seen[i].hits += 1
                seen[i].bestConfidence = max(seen[i].bestConfidence, s.confidence)
                seen[i].lastSeen = now
                if let floorY {
                    seen[i].heightSum += s.position.y - floorY
                    seen[i].heightCount += 1
                }
            } else {
                var new = Seen(kind: s.kind, position: s.position, hits: 1, bestConfidence: s.confidence, lastSeen: now)
                if let floorY {
                    new.heightSum = s.position.y - floorY
                    new.heightCount = 1
                }
                seen.append(new)
            }
        }

        let allowDoubt = NaviSettings.shared.announceDoubt
        for i in seen.indices where !seen[i].announced && seen[i].hits >= 2 {
            let doubtful = seen[i].kind == .stairs && seen[i].bestConfidence < Patrol.sureStairsConfidence
            if doubtful && !allowDoubt { continue }
            seen[i].announced = true
            let height = seen[i].heightCount > 0 ? seen[i].heightSum / seen[i].heightCount : nil
            onItem?(Item(kind: seen[i].kind, position: seen[i].position, height: height, doubtful: doubtful))
        }
    }
}
