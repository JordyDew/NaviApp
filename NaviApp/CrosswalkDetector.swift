import ARKit
import simd

/// Finds zebra crossings from the stripes on the ground: it looks along lines on the
/// floor in front of the wearer (known through ARKit and the LiDAR floor height) and
/// checks the camera image for a regular bright-dark-bright pattern.
///
/// Two checks keep out look-alikes such as striped papers on a table: within LiDAR range,
/// every sample must really be the floor (the measured depth matches where the floor
/// should be), and the pattern must be seen along at least two neighbouring lines, so it
/// is wide like a real crossing.
enum CrosswalkDetector {
    private static let nearest: Float = 1.5
    private static let farthest: Float = 9
    private static let sampleStep: Float = 0.1
    /// Belgian stripes and gaps are about 0.5 m; seen at an angle they look longer.
    private static let runLength: ClosedRange<Float> = 0.3...1.2
    private static let minStripes = 3
    private static let minContrast: Float = 40
    /// Beyond this, LiDAR depth is not trusted and the floor check is skipped.
    private static let lidarRange: Float = 5
    /// Neighbouring lines (5 degrees apart) that must show the pattern at the same spot.
    private static let minLines = 2

    /// Ground positions of likely crossings in this frame. Run off the main thread.
    static func detect(_ image: CVPixelBuffer, camera: ARCamera, floorY: Float, depthMap: CVPixelBuffer?) -> [simd_float3] {
        guard CVPixelBufferGetPlaneCount(image) >= 1 else { return [] }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return [] }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let luma = base.assumingMemoryBound(to: UInt8.self)

        let t = camera.transform
        let origin = simd_float3(t.columns.3.x, floorY, t.columns.3.z)
        var forward = -simd_float3(t.columns.2.x, 0, t.columns.2.z)
        guard simd_length(forward) > 0.3 else { return [] }
        forward = simd_normalize(forward)
        let right = simd_float3(-forward.z, 0, forward.x)
        let view = t.inverse
        let resolution = camera.imageResolution

        // Depth map, to check that a sample is really the floor.
        if let depthMap { CVPixelBufferLockBaseAddress(depthMap, .readOnly) }
        defer { if let depthMap { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) } }
        let depthBase = depthMap.flatMap { CVPixelBufferGetBaseAddress($0) }
        let depthWidth = depthMap.map { CVPixelBufferGetWidth($0) } ?? 0
        let depthHeight = depthMap.map { CVPixelBufferGetHeight($0) } ?? 0
        let depthRowBytes = depthMap.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        func measuredDepth(_ normalized: CGPoint) -> Float? {
            guard let depthBase, depthWidth > 0, depthHeight > 0 else { return nil }
            let x = min(depthWidth - 1, max(0, Int(normalized.x * CGFloat(depthWidth))))
            let y = min(depthHeight - 1, max(0, Int(normalized.y * CGFloat(depthHeight))))
            let d = depthBase.advanced(by: y * depthRowBytes).assumingMemoryBound(to: Float32.self)[x]
            return d.isFinite && d > 0.1 ? d : nil
        }

        func brightness(at p: simd_float3) -> Float? {
            let inCamera = view * simd_float4(p, 1)
            guard inCamera.z < -0.2 else { return nil } // behind the camera
            let px = camera.projectPoint(p, orientation: .landscapeRight, viewportSize: resolution)
            let x = Int(px.x), y = Int(px.y)
            guard x >= 1, y >= 1, x < width - 1, y < height - 1 else { return nil }
            // Something in front of the floor here (a table, a person): not a floor sample.
            let expected = -inCamera.z
            if expected < lidarRange,
               let measured = measuredDepth(CGPoint(x: px.x / resolution.width, y: px.y / resolution.height)),
               abs(measured - expected) > max(0.15, expected * 0.06) {
                return nil
            }
            var sum = 0
            for dy in -1...1 {
                let row = luma.advanced(by: (y + dy) * rowBytes)
                for dx in -1...1 { sum += Int(row[x + dx]) }
            }
            return Float(sum) / 9
        }

        var found: [simd_float3] = []
        for degrees in stride(from: Float(-30), through: 30, by: 5) {
            let a = degrees * .pi / 180
            let direction = forward * cos(a) + right * sin(a)
            var profile: [Float?] = []
            for s in stride(from: nearest, through: farthest, by: sampleStep) {
                profile.append(brightness(at: origin + direction * s))
            }
            if let middle = stripeCentre(profile) {
                found.append(origin + direction * middle)
            }
        }
        return merge(found).filter { $0.count >= minLines }.map { $0.centre }
    }

    /// Distance along the line to the middle of a run of at least `minStripes` regular
    /// stripes, or nil.
    private static func stripeCentre(_ profile: [Float?]) -> Float? {
        let values = profile.compactMap { $0 }.sorted()
        guard values.count > 20 else { return nil }
        let low = values[values.count / 5]
        let high = values[values.count * 4 / 5]
        guard high - low >= minContrast else { return nil }
        let threshold = (low + high) / 2

        // Maximal runs of bright or dark samples; a gap in the profile ends a run.
        struct Run { let bright: Bool; let start: Int; var count: Int; let afterGap: Bool }
        var runs: [Run] = []
        var gap = true
        for (i, value) in profile.enumerated() {
            guard let value else { gap = true; continue }
            let bright = value >= threshold
            if !gap, let last = runs.last, last.bright == bright {
                runs[runs.count - 1].count += 1
            } else {
                runs.append(Run(bright: bright, start: i, count: 1, afterGap: gap))
            }
            gap = false
        }

        // Longest chain of runs that all have stripe-like lengths.
        var best: (start: Int, end: Int, stripes: Int)?
        var chainStart: Int?
        var stripes = 0
        for (i, run) in runs.enumerated() {
            let length = Float(run.count) * sampleStep
            let fits = runLength.contains(length) && !(run.afterGap && chainStart != nil)
            if fits {
                if chainStart == nil { chainStart = i; stripes = 0 }
                if run.bright { stripes += 1 }
                if stripes >= minStripes, let start = chainStart, stripes > (best?.stripes ?? 0) {
                    best = (start, i, stripes)
                }
            } else {
                chainStart = nil
                stripes = 0
                if runLength.contains(length) { chainStart = i; stripes = run.bright ? 1 : 0 }
            }
        }
        guard let best else { return nil }
        let first = runs[best.start].start
        let last = runs[best.end].start + runs[best.end].count
        return nearest + Float(first + last) / 2 * sampleStep
    }

    /// Groups hits less than a metre apart; returns each group's centre and size.
    private static func merge(_ points: [simd_float3]) -> [(centre: simd_float3, count: Int)] {
        var groups: [[simd_float3]] = []
        for p in points {
            if let i = groups.firstIndex(where: { Geometry.horizontalDistance($0[0], p) < 1.0 }) {
                groups[i].append(p)
            } else {
                groups.append([p])
            }
        }
        return groups.map { g in (g.reduce(simd_float3(), +) / Float(g.count), g.count) }
    }
}
