import ARKit
import simd

/// A rough top-down map of the floor around the wearer, built from LiDAR depth:
/// which 10 cm cells have floor seen in them, and which hold something to walk into.
/// Used to find a free way around a large obstacle.
final class SpaceMap {
    enum Plan {
        case clearAhead
        /// Turn by `angle` degrees (positive = right) and walk to `waypoint`.
        case detour(angle: Float, waypoint: simd_float3, distance: Float)
        case blocked
    }

    private struct Key: Hashable {
        let x: Int32
        let z: Int32
    }

    private struct Cell {
        var occupied: Float = 0
        var floor: Float = 0
        var updated: TimeInterval = 0
    }

    private let cellSize: Float = 0.1
    private let radius: Float = 4
    private let maxAge: TimeInterval = 10
    private let corridorHalfWidth: Float = 0.3
    private let minObstacleHeight: Float = 0.3   // lower things are left to the cane
    private let aboveHead: Float = 0.6           // above the phone

    private let queue = DispatchQueue(label: "naviapp.space", qos: .utility)
    private var cells: [Key: Cell] = [:]
    private var floorY: Float?
    private var passes = 0

    // Main-thread state
    /// Latest estimate of the floor height in world space, for use on the main thread.
    private(set) var floorHeight: Float?
    private var busy = false
    private var lastRun: TimeInterval = 0

    /// Call for every AR frame on the main thread.
    func process(_ frame: ARFrame) {
        let now = frame.timestamp
        guard !busy, now - lastRun >= 0.2, case .normal = frame.camera.trackingState,
              let depth = frame.sceneDepth ?? frame.smoothedSceneDepth else { return }
        busy = true
        lastRun = now
        let depthMap = depth.depthMap
        let confidence = depth.confidenceMap
        let camera = frame.camera
        queue.async { [weak self] in
            let floor = self?.integrate(depthMap: depthMap, confidence: confidence, camera: camera, now: now)
            DispatchQueue.main.async {
                self?.busy = false
                if let floor { self?.floorHeight = floor }
            }
        }
    }

    func reset() {
        floorHeight = nil
        queue.async { [weak self] in
            self?.cells = [:]
            self?.floorY = nil
        }
    }

    /// Looks for a free corridor along `heading` (horizontal unit vector), or else the
    /// smallest turn that leads around what blocks it. Calls back on the main thread.
    func plan(from position: simd_float3, heading: simd_float3, completion: @escaping (Plan) -> Void) {
        queue.async { [weak self] in
            let result = self?.computePlan(from: position, heading: heading) ?? .blocked
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - On `queue`

    private func key(_ p: simd_float3) -> Key {
        Key(x: Int32((p.x / cellSize).rounded(.down)), z: Int32((p.z / cellSize).rounded(.down)))
    }

    /// Adds one depth frame to the map and returns the current floor height.
    @discardableResult
    private func integrate(depthMap: CVPixelBuffer, confidence: CVPixelBuffer?, camera: ARCamera, now: TimeInterval) -> Float? {
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        if let confidence { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }

        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return floorY }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confBase = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confRowBytes = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let t = camera.transform.columns.3
        let cameraPosition = simd_float3(t.x, t.y, t.z)

        var points: [simd_float3] = []
        points.reserveCapacity(width * height / 16)
        let step = 4
        for y in stride(from: 0, to: height, by: step) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            let confRow = confBase?.advanced(by: y * confRowBytes).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: 0, to: width, by: step) {
                let d = row[x]
                guard d.isFinite, d > 0.2, d < 5 else { continue }
                if let confRow, confRow[x] < UInt8(ARConfidenceLevel.medium.rawValue) { continue }
                let p = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                points.append(Geometry.worldPoint(p, depth: d, camera: camera))
            }
        }

        // Floor: the low end of points well below the phone, smoothed over time.
        let low = points.map(\.y).filter { $0 < cameraPosition.y - 0.7 }.sorted()
        if low.count > 30 {
            let candidate = low[low.count / 10]
            let drop = cameraPosition.y - candidate
            if drop > 0.8, drop < 1.9 {
                floorY = floorY.map { $0 * 0.8 + candidate * 0.2 } ?? candidate
            }
        }
        guard let floorY else { return nil }
        let headTop = cameraPosition.y + aboveHead

        for p in points where Geometry.horizontalDistance(p, cameraPosition) < radius {
            let h = p.y - floorY
            let k = key(p)
            var cell = cells[k] ?? Cell()
            if h < 0.12 {
                cell.floor = min(cell.floor + 1, 20)
                cell.occupied = max(0, cell.occupied - 0.5)
            } else if h >= minObstacleHeight, p.y <= headTop {
                cell.occupied = min(cell.occupied + 1, 20)
            } else {
                continue
            }
            cell.updated = now
            cells[k] = cell
        }

        passes += 1
        if passes % 10 == 0 {
            cells = cells.filter { now - $0.value.updated < maxAge }
        }
        return floorY
    }

    private func isOccupied(_ p: simd_float3) -> Bool {
        (cells[key(p)]?.occupied ?? 0) >= 2
    }

    private func floorSeen(_ p: simd_float3) -> Bool {
        (cells[key(p)]?.floor ?? 0) >= 1
    }

    /// True if a shoulder-wide strip from `start` along `direction` is free of obstacles
    /// and enough of its floor has been seen to trust that.
    private func corridorFree(from start: simd_float3, direction: simd_float3, near: Float, length: Float) -> Bool {
        let right = simd_float3(-direction.z, 0, direction.x)
        var seen = 0
        var total = 0
        for s in stride(from: near, through: length, by: cellSize) {
            for l in stride(from: -corridorHalfWidth, through: corridorHalfWidth, by: cellSize) {
                let q = start + direction * s + right * l
                if isOccupied(q) { return false }
                total += 1
                if floorSeen(q) { seen += 1 }
            }
        }
        return total > 0 && Float(seen) / Float(total) >= 0.35
    }

    private static func rotate(_ v: simd_float3, degrees: Float) -> simd_float3 {
        let a = degrees * .pi / 180
        let right = simd_float3(-v.z, 0, v.x)
        return simd_normalize(v * cos(a) + right * sin(a))
    }

    private func computePlan(from position: simd_float3, heading: simd_float3) -> Plan {
        guard floorY != nil else { return .blocked }
        let start = simd_float3(position.x, 0, position.z)
        let forward = simd_normalize(simd_float3(heading.x, 0, heading.z))

        if corridorFree(from: start, direction: forward, near: 0.3, length: 2.5) {
            return .clearAhead
        }

        for angle: Float in [15, -15, 30, -30, 45, -45, 60, -60, 75, -75, 90, -90] {
            let direction = Self.rotate(forward, degrees: angle)
            guard corridorFree(from: start, direction: direction, near: 0.3, length: 1.5) else { continue }
            // Walk along the free direction until the original heading opens up again.
            var distance: Float = 1.5
            for s in stride(from: Float(0.5), through: 2.5, by: 0.25) {
                guard corridorFree(from: start, direction: direction, near: 0.3, length: s) else { break }
                if corridorFree(from: start + direction * s, direction: forward, near: 0, length: 2.0) {
                    distance = s
                    break
                }
            }
            let waypoint = simd_float3(position.x, position.y, position.z) + direction * distance
            return .detour(angle: angle, waypoint: waypoint, distance: distance)
        }
        return .blocked
    }
}
