import ARKit
import UIKit
import simd

/// Watches the LiDAR depth in a shoulder-wide corridor in front of the wearer for three
/// things, each with its own sound, panned to the side it is on:
/// - head height: something high up that does not reach the ground (branch, sign, mirror);
/// - near: anything in the way closer than the set distance;
/// - drop: the floor falls away ahead (stairs down, platform edge, high curb).
final class ObstacleWatcher {
    enum Alert: Hashable { case headHeight, near, drop }

    struct Options {
        var headHeight = true
        var near = false
        var drop = false
    }

    /// First time an alert appears (after quiet): kind, angle in degrees (+ right), distance.
    var onAlert: ((Alert, Float, Float) -> Void)?

    private let corridorHalfWidth: Float = 0.35
    private let nearest: Float = 0.3
    private let binSize: Float = 0.15
    private let minUpperPoints = 4

    private let queue = DispatchQueue(label: "naviapp.obstacles", qos: .userInitiated)
    private let earcons: EarconPlayer
    private let haptic = UIImpactFeedbackGenerator(style: .heavy)

    private var busy = false
    private var lastRun: TimeInterval = 0
    private var states: [Alert: State] = [:]

    private struct State {
        var hits = 0
        var misses = 0
        var distance: Float?
        var angle: Float = 0
        var nextSoundAt: TimeInterval = 0
    }

    private struct Finding {
        let distance: Float
        let angle: Float
    }

    init(earcons: EarconPlayer) {
        self.earcons = earcons
    }

    func reset() {
        states = [:]
    }

    /// Call for every AR frame on the main thread while warnings are wanted.
    func process(_ frame: ARFrame, floorY: Float?, options: Options) {
        let now = frame.timestamp
        soundIfDue(now: now)

        guard !busy, now - lastRun >= 0.1, case .normal = frame.camera.trackingState,
              let depth = frame.sceneDepth ?? frame.smoothedSceneDepth else { return }
        busy = true
        lastRun = now
        let depthMap = depth.depthMap
        let confidence = depth.confidenceMap
        let camera = frame.camera
        let settings = NaviSettings.shared
        let limits = (head: Float(settings.headHeightDistance), near: Float(settings.nearObstacleDistance), drop: Float(settings.dropDistance))

        queue.async { [weak self] in
            guard let self else { return }
            let found = self.scan(depthMap: depthMap, confidence: confidence, camera: camera, floorY: floorY,
                                  options: options, limits: limits)
            DispatchQueue.main.async {
                self.busy = false
                self.update(found, options: options, now: now)
            }
        }
    }

    private func update(_ found: [Alert: Finding], options: Options, now: TimeInterval) {
        let active: [(Alert, Bool)] = [(.headHeight, options.headHeight), (.near, options.near), (.drop, options.drop)]
        for (alert, enabled) in active {
            var state = states[alert] ?? State()
            if enabled, let finding = found[alert] {
                state.hits += 1
                state.misses = 0
                // Readings in a row before warning, to skip noisy frames; an edge needs three.
                if state.hits >= (alert == .drop ? 3 : 2) {
                    if state.distance == nil {
                        haptic.impactOccurred()
                        state.nextSoundAt = now
                        onAlert?(alert, finding.angle, finding.distance)
                    }
                    state.distance = finding.distance
                    state.angle = finding.angle
                }
            } else {
                state.misses += 1
                state.hits = 0
                if state.misses >= 2 || !enabled { state.distance = nil }
            }
            states[alert] = state
        }
        soundIfDue(now: now)
    }

    private func soundIfDue(now: TimeInterval) {
        for (alert, state) in states {
            guard let distance = state.distance, now >= state.nextSoundAt else { continue }
            let pan = EarconPlayer.pan(forAngle: state.angle)
            let interval: TimeInterval
            switch alert {
            case .headHeight:
                earcons.play(.headHeight, pan: pan)
                interval = distance < 0.7 ? 0.18 : distance < 1.0 ? 0.35 : 0.6
            case .near:
                earcons.play(.nearObstacle, pan: pan)
                interval = distance < 0.5 ? 0.25 : 0.6
            case .drop:
                earcons.play(.drop, pan: pan)
                interval = 2
            }
            states[alert]?.nextSoundAt = now + interval
        }
    }

    // MARK: - Depth scan (on `queue`)

    private func scan(depthMap: CVPixelBuffer, confidence: CVPixelBuffer?, camera: ARCamera, floorY: Float?,
                      options: Options, limits: (head: Float, near: Float, drop: Float)) -> [Alert: Finding] {
        let t = camera.transform
        let origin = t.position
        var forward = -simd_float3(t.columns.2.x, 0, t.columns.2.z)
        guard simd_length(forward) > 0.3 else { return [:] } // phone pointing at floor or sky
        forward = simd_normalize(forward)
        let right = simd_float3(-forward.z, 0, forward.x)

        // Heights relative to the phone on the chest.
        let upperBand: ClosedRange<Float> = -0.2...0.6       // chest to above the head
        let lowerBand: ClosedRange<Float> = -0.75...(-0.45)  // waist height
        let floorRelative = floorY.map { $0 - origin.y }
        let bodyLow = (floorRelative ?? -1.3) + 0.3          // ignore what the cane finds
        let dropBelow = (floorRelative ?? -10) - 0.2

        let farthest = max(limits.head, limits.near, limits.drop)
        let binCount = Int(ceil(farthest / binSize)) + 1
        var upper = [Int](repeating: 0, count: binCount)
        var lower = [Int](repeating: 0, count: binCount)
        var upperSide = [Float](repeating: 0, count: binCount)
        var nearHit: Finding?
        var dropHit: Finding?
        var dropCount = 0
        var floorBeforeDrop: [Float] = []

        Geometry.forEachDepth(depthMap, confidence: confidence, step: 3, range: 0.1...5) { p, d in
            let v = Geometry.worldPoint(p, depth: d, camera: camera) - origin
            let ahead = simd_dot(v, forward)
            let side = simd_dot(v, right)
            guard ahead >= nearest, ahead <= farthest, abs(side) <= corridorHalfWidth else { return }
            let angle = atan2(side, ahead) * 180 / .pi

            if options.headHeight, ahead <= limits.head {
                let bin = Int(ahead / binSize)
                if upperBand.contains(v.y) {
                    upper[bin] += 1
                    upperSide[bin] += angle
                } else if lowerBand.contains(v.y) {
                    lower[bin] += 1
                }
            }
            if options.near, ahead <= limits.near, v.y >= bodyLow, v.y <= 0.6,
               ahead < (nearHit?.distance ?? .infinity) {
                nearHit = Finding(distance: ahead, angle: angle)
            }
            if options.drop, let floorRelative, ahead <= limits.drop {
                if v.y < dropBelow {
                    dropCount += 1
                    if ahead < (dropHit?.distance ?? .infinity) { dropHit = Finding(distance: ahead, angle: angle) }
                } else if abs(v.y - floorRelative) < 0.1 {
                    floorBeforeDrop.append(ahead)
                }
            }
        }

        var result: [Alert: Finding] = [:]
        if options.headHeight {
            for bin in 0..<binCount where upper[bin] >= minUpperPoints {
                let below = (max(0, bin - 1)...min(binCount - 1, bin + 1)).reduce(0) { $0 + lower[$1] }
                if below < 2 {
                    result[.headHeight] = Finding(distance: Float(bin) * binSize, angle: upperSide[bin] / Float(upper[bin]))
                    break
                }
            }
        }
        if let nearHit { result[.near] = nearHit }
        // A real edge: enough points below the floor, and floor seen between you and them.
        // Without floor in front, it is more likely a wrong floor height than an edge.
        if let dropHit, dropCount >= 6, floorBeforeDrop.filter({ $0 < dropHit.distance }).count >= 5 {
            result[.drop] = dropHit
        }
        return result
    }
}
