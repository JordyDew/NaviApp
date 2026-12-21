import ARKit
import simd

extension simd_float4x4 {
    /// The translation part: where a camera or anchor is in world space.
    var position: simd_float3 { simd_float3(columns.3.x, columns.3.y, columns.3.z) }
}

enum Geometry {
    /// Converts a normalized upright (portrait, top-left origin) rect to the
    /// native landscape sensor image (top-left origin). Upright (ux, uy) = native (1 - ly, lx).
    static func nativeRect(fromUpright b: CGRect) -> CGRect {
        CGRect(x: b.minY, y: 1 - b.maxX, width: b.height, height: b.width)
    }

    /// Share of `a` that `b` covers.
    static func coverage(of a: CGRect, by b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull, a.width > 0, a.height > 0 else { return 0 }
        return (i.width * i.height) / (a.width * a.height)
    }

    /// Visits LiDAR depth samples (metres) of at least medium confidence within `range`,
    /// with their normalized native image position. `region` limits it to part of the
    /// image (normalized native coordinates); `step` skips pixels.
    static func forEachDepth(_ depthMap: CVPixelBuffer, confidence: CVPixelBuffer?,
                             region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                             step: Int, range: ClosedRange<Float>,
                             _ visit: (CGPoint, Float) -> Void) {
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        if let confidence { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }

        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confBase = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confRowBytes = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        let minimumConfidence = UInt8(ARConfidenceLevel.medium.rawValue)

        let x0 = max(0, Int(region.minX * CGFloat(width)))
        let x1 = min(width - 1, Int(region.maxX * CGFloat(width)))
        let y0 = max(0, Int(region.minY * CGFloat(height)))
        let y1 = min(height - 1, Int(region.maxY * CGFloat(height)))
        guard x1 >= x0, y1 >= y0 else { return }
        let step = max(1, step)

        for y in stride(from: y0, through: y1, by: step) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            let confRow = confBase?.advanced(by: y * confRowBytes).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: x0, through: x1, by: step) {
                let d = row[x]
                guard d.isFinite, range.contains(d) else { continue }
                if let confRow, confRow[x] < minimumConfidence { continue }
                visit(CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height)), d)
            }
        }
    }

    /// Nearest-surface depth (metres) inside the middle of `rect` (normalized native coordinates).
    static func sampleDepth(_ depthMap: CVPixelBuffer, confidence: CVPixelBuffer?, in rect: CGRect) -> Float? {
        let inner = rect.insetBy(dx: rect.width * 0.3, dy: rect.height * 0.3)
        // About 12 samples across the smaller side of the region.
        let pixelsAcross = min(inner.width * CGFloat(CVPixelBufferGetWidth(depthMap)),
                               inner.height * CGFloat(CVPixelBufferGetHeight(depthMap)))
        var values: [Float] = []
        forEachDepth(depthMap, confidence: confidence, region: inner, step: Int(pixelsAcross) / 12, range: 0.2...100) { _, d in
            values.append(d)
        }
        guard values.count >= 3 else { return nil }
        values.sort()
        return values[values.count * 3 / 10]
    }

    /// World position of a normalized native image point at the given depth.
    static func worldPoint(_ p: CGPoint, depth: Float, camera: ARCamera) -> simd_float3 {
        let local = cameraDirection(p, camera: camera) * depth
        let world = camera.transform * simd_float4(local, 1)
        return simd_float3(world.x, world.y, world.z)
    }

    /// World-space ray through a normalized native image point.
    static func ray(_ p: CGPoint, camera: ARCamera) -> (origin: simd_float3, direction: simd_float3) {
        let local = cameraDirection(p, camera: camera)
        let world = camera.transform * simd_float4(local, 0)
        let c = camera.transform.columns.3
        return (simd_float3(c.x, c.y, c.z), simd_normalize(simd_float3(world.x, world.y, world.z)))
    }

    /// Direction in camera space (x right, y up, looking down -z) with z = -1.
    private static func cameraDirection(_ p: CGPoint, camera: ARCamera) -> simd_float3 {
        let k = camera.intrinsics
        let u = Float(p.x) * Float(camera.imageResolution.width)
        let v = Float(p.y) * Float(camera.imageResolution.height)
        let x = (u - k[2][0]) / k[0][0]
        let y = (v - k[2][1]) / k[1][1]
        return simd_float3(x, -y, -1)
    }

    static func horizontalDistance(_ a: simd_float3, _ b: simd_float3) -> Float {
        simd_length(simd_float2(a.x - b.x, a.z - b.z))
    }

    /// Horizontal distance (m) and angle (degrees, positive = to the right) from the
    /// wearer to `target`, using the direction the camera faces.
    static func relative(_ target: simd_float3, from camera: simd_float4x4) -> (distance: Float, angle: Float) {
        let c = camera.columns
        let position = simd_float3(c.3.x, c.3.y, c.3.z)
        var forward = -simd_float3(c.2.x, 0, c.2.z)
        if simd_length(forward) < 0.15 {
            // Camera points almost straight up or down: fall back to the phone's top edge.
            forward = simd_float3(c.1.x, 0, c.1.z)
        }
        forward = simd_normalize(forward)
        let right = simd_float3(-forward.z, 0, forward.x)
        let v = simd_float3(target.x - position.x, 0, target.z - position.z)
        let angle = atan2(simd_dot(v, right), simd_dot(v, forward)) * 180 / .pi
        return (simd_length(v), angle)
    }
}

enum Phrases {
    static func distance(_ d: Float) -> String {
        if d < 1 { return "minder dan 1 meter" }
        if d < 3 {
            let halves = Int((d * 2).rounded())
            return halves % 2 == 0 ? "\(halves / 2) meter" : "\(halves / 2),5 meter"
        }
        return "\(Int(d.rounded())) meter"
    }

    /// Direction buckets: 0 straight ahead, ±1 slightly, ±2 left/right, ±3 sharp, ±4 behind.
    static func bucket(_ angle: Float) -> Int {
        let a = abs(angle)
        let size: Int
        switch a {
        case ..<12: size = 0
        case ..<35: size = 1
        case ..<80: size = 2
        case ..<135: size = 3
        default: size = 4
        }
        return angle < 0 ? -size : size
    }

    static func direction(_ angle: Float) -> String {
        let b = bucket(angle)
        let side = b < 0 ? "links" : "rechts"
        switch abs(b) {
        case 0: return "recht voor je"
        case 1: return "iets naar \(side)"
        case 2: return side
        case 3: return "scherp \(side)"
        default: return "achter je, draai naar \(side)"
        }
    }
}
