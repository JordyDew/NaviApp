import ARKit
import AVFoundation
import UIKit
import simd

/// Warns with beeps and a haptic tap for obstacles at head or chest height that a cane
/// does not reach: branches, signs, open truck doors. Looks for LiDAR points in a corridor
/// in front of the wearer, high up, with nothing below them at the same distance.
/// Anything that also reaches down (a wall, a person) is left to the cane.
final class HeadObstacleWatcher {
    // Corridor in front of the wearer, in metres relative to the phone on the chest.
    private let corridorHalfWidth: Float = 0.35
    private let nearest: Float = 0.35
    private let farthest: Float = 1.5
    private let upperBand: ClosedRange<Float> = -0.2...0.6   // chest to above the head
    private let lowerBand: ClosedRange<Float> = -0.75...(-0.45) // waist height
    private let binSize: Float = 0.15
    private let minUpperPoints = 4

    private let queue = DispatchQueue(label: "naviapp.obstacles", qos: .userInitiated)
    private let beeper = Beeper()
    private let haptic = UIImpactFeedbackGenerator(style: .heavy)

    private var busy = false
    private var lastRun: TimeInterval = 0
    private var hitStreak = 0
    private var missStreak = 0
    private var distance: Float?
    private var nextBeepAt: TimeInterval = 0

    /// Call for every AR frame on the main thread while warnings should be active.
    func process(_ frame: ARFrame) {
        let now = frame.timestamp
        beepIfDue(now: now)

        guard !busy, now - lastRun >= 0.1, case .normal = frame.camera.trackingState,
              let depth = frame.sceneDepth ?? frame.smoothedSceneDepth else { return }
        busy = true
        lastRun = now
        let depthMap = depth.depthMap
        let confidence = depth.confidenceMap
        let camera = frame.camera

        queue.async { [weak self] in
            guard let self else { return }
            let found = self.nearestOverhang(depthMap: depthMap, confidence: confidence, camera: camera)
            DispatchQueue.main.async {
                self.busy = false
                self.update(found, now: now)
            }
        }
    }

    func reset() {
        hitStreak = 0
        missStreak = 0
        distance = nil
    }

    private func update(_ found: Float?, now: TimeInterval) {
        if let found {
            hitStreak += 1
            missStreak = 0
            // Two readings in a row before warning, to skip single noisy frames.
            guard hitStreak >= 2 else { return }
            if distance == nil {
                haptic.impactOccurred()
                nextBeepAt = now
            }
            distance = found
            beepIfDue(now: now)
        } else {
            missStreak += 1
            hitStreak = 0
            if missStreak >= 2 { distance = nil }
        }
    }

    private func beepIfDue(now: TimeInterval) {
        guard let distance, now >= nextBeepAt else { return }
        beeper.beep()
        let interval: TimeInterval = distance < 0.7 ? 0.18 : distance < 1.0 ? 0.35 : 0.6
        nextBeepAt = now + interval
    }

    /// Forward distance (m) to the nearest overhanging obstacle, or nil.
    private func nearestOverhang(depthMap: CVPixelBuffer, confidence: CVPixelBuffer?, camera: ARCamera) -> Float? {
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        if let confidence { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }

        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confBase = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confRowBytes = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let t = camera.transform
        let origin = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var forward = -simd_float3(t.columns.2.x, 0, t.columns.2.z)
        guard simd_length(forward) > 0.3 else { return nil } // phone pointing at floor or sky
        forward = simd_normalize(forward)
        let right = simd_float3(-forward.z, 0, forward.x)

        let binCount = Int(ceil(farthest / binSize)) + 1
        var upper = [Int](repeating: 0, count: binCount)
        var lower = [Int](repeating: 0, count: binCount)

        let step = 3
        for y in stride(from: 0, to: height, by: step) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            let confRow = confBase?.advanced(by: y * confRowBytes).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: 0, to: width, by: step) {
                let d = row[x]
                guard d.isFinite, d > 0.1, d < 3 else { continue }
                if let confRow, confRow[x] < UInt8(ARConfidenceLevel.medium.rawValue) { continue }

                let p = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                let v = Geometry.worldPoint(p, depth: d, camera: camera) - origin
                let ahead = simd_dot(v, forward)
                guard ahead >= nearest, ahead <= farthest, abs(simd_dot(v, right)) <= corridorHalfWidth else { continue }

                let bin = Int(ahead / binSize)
                if upperBand.contains(v.y) { upper[bin] += 1 }
                else if lowerBand.contains(v.y) { lower[bin] += 1 }
            }
        }

        for bin in 0..<binCount where upper[bin] >= minUpperPoints {
            let below = (max(0, bin - 1)...min(binCount - 1, bin + 1)).reduce(0) { $0 + lower[$1] }
            if below < 2 { return Float(bin) * binSize }
        }
        return nil
    }
}

/// A short high beep that plays even with the ring switch on silent.
private final class Beeper {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer?

    init() {
        let sampleRate = 44_100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
        let frames = AVAudioFrameCount(sampleRate * 0.07)
        if let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
           let samples = buffer.floatChannelData?[0] {
            buffer.frameLength = frames
            let fade = Int(sampleRate * 0.005)
            for i in 0..<Int(frames) {
                let envelope = Float(min(1, Double(min(i, Int(frames) - i)) / Double(fade)))
                samples[i] = sin(2 * .pi * 1500 * Float(i) / Float(sampleRate)) * 0.6 * envelope
            }
            self.buffer = buffer
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
        } else {
            self.buffer = nil
        }
    }

    func beep() {
        guard let buffer else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }
}
