import ARKit
import simd
import Vision

/// A block of text that belongs together, such as one sign.
struct SignText {
    let text: String
    /// Normalized box in the upright (portrait) image, origin top-left.
    let box: CGRect
    /// World position of the sign, if it could be measured.
    var position: simd_float3?
    /// Arrows next to the text, as spoken directions ("naar rechts").
    var arrows: [String] = []
}

/// An arrow shape found in the image.
private struct Arrow {
    let direction: String
    /// Centre in the upright image, origin top-left.
    let center: CGPoint
}

/// Reads signs in a camera frame with Vision text recognition.
enum SignReader {
    /// Recognizes text, groups lines into signs and returns them biggest first.
    /// Run off the main thread.
    static func read(_ pixelBuffer: CVPixelBuffer, depthMap: CVPixelBuffer?, confidence: CVPixelBuffer?, camera: ARCamera) -> [SignText] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["nl-NL", "fr-FR", "en-US", "de-DE"]
        request.minimumTextHeight = 0.015

        // Arrows can be dark on light or light on dark (white on a blue sign).
        let darkShapes = VNDetectContoursRequest()
        darkShapes.detectsDarkOnLight = true
        darkShapes.contrastAdjustment = 1.5
        darkShapes.maximumImageDimension = 1024
        let lightShapes = VNDetectContoursRequest()
        lightShapes.detectsDarkOnLight = false
        lightShapes.contrastAdjustment = 1.5
        lightShapes.maximumImageDimension = 1024

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
        do {
            try handler.perform([request, darkShapes, lightShapes])
        } catch {
            return []
        }

        let lines: [(text: String, box: CGRect)] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.4 else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2 else { return nil }
            let b = observation.boundingBox
            return (text, CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
        }

        let textBoxes = lines.map(\.box)
        let contourObservations = (darkShapes.results ?? []) + (lightShapes.results ?? [])
        let arrows = dedupe(contourObservations.flatMap { findArrows(in: $0, avoiding: textBoxes) })

        return group(lines).map { sign in
            var sign = sign
            sign.arrows = arrows.filter { belongsTo($0, sign.box) }.map(\.direction)
            let native = Geometry.nativeRect(fromUpright: sign.box)
            if let depthMap, let z = Geometry.sampleDepth(depthMap, confidence: confidence, in: native) {
                sign.position = Geometry.worldPoint(CGPoint(x: native.midX, y: native.midY), depth: z, camera: camera)
            }
            return sign
        }
    }

    /// Joins lines that sit close together (one below the other, overlapping sideways) into signs.
    private static func group(_ lines: [(text: String, box: CGRect)]) -> [SignText] {
        var groups: [[Int]] = []
        var assigned = [Int?](repeating: nil, count: lines.count)

        for i in lines.indices {
            if assigned[i] == nil {
                assigned[i] = groups.count
                groups.append([i])
            }
            let gi = assigned[i]!
            for j in lines.indices where j > i && assigned[j] == nil {
                if belongTogether(lines[i].box, lines[j].box) {
                    assigned[j] = gi
                    groups[gi].append(j)
                }
            }
        }

        let signs = groups.map { members -> SignText in
            let sorted = members.sorted { lines[$0].box.minY < lines[$1].box.minY }
            let box = sorted.map { lines[$0].box }.reduce(CGRect.null) { $0.union($1) }
            return SignText(text: sorted.map { lines[$0].text }.joined(separator: ". "), box: box, position: nil)
        }
        return signs.sorted { $0.box.width * $0.box.height > $1.box.width * $1.box.height }
    }

    /// An arrow belongs to a sign when it sits on the same band, just left or right of the text.
    private static func belongsTo(_ arrow: Arrow, _ box: CGRect) -> Bool {
        let lineHeight = max(box.height, 0.01)
        let near = box.insetBy(dx: -max(lineHeight * 4, box.width * 0.3), dy: -lineHeight)
        return near.contains(arrow.center)
    }

    private static func dedupe(_ arrows: [Arrow]) -> [Arrow] {
        var kept: [Arrow] = []
        for a in arrows where !kept.contains(where: { hypot($0.center.x - a.center.x, $0.center.y - a.center.y) < 0.015 }) {
            kept.append(a)
        }
        return kept
    }

    /// Finds arrow shapes: a polygon of 6 to 10 corners, longer than wide, with a wide
    /// head at one end and a narrow shaft at the other. The head end gives the direction.
    private static func findArrows(in observation: VNContoursObservation, avoiding textBoxes: [CGRect]) -> [Arrow] {
        // Upright image aspect (portrait 3:4), so angles are not skewed.
        let width: Float = 3, height: Float = 4
        var arrows: [Arrow] = []
        for index in 0..<observation.contourCount {
            guard let contour = try? observation.contour(at: index) else { continue }
            let points = contour.normalizedPoints // origin bottom-left
            guard points.count >= 12 else { continue }

            var minX: Float = 1, maxX: Float = 0, minY: Float = 1, maxY: Float = 0
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, 1 - p.y); maxY = max(maxY, 1 - p.y)
            }
            let box = CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
            let area = box.width * box.height
            guard area > 0.0003, area < 0.04, min(box.width, box.height) > 0.008 else { continue }
            let center = CGPoint(x: box.midX, y: box.midY)
            if textBoxes.contains(where: { $0.insetBy(dx: -0.005, dy: -0.005).contains(center) }) { continue }

            let epsilon = Float(min(box.width, box.height)) * 0.08
            guard let polygon = try? contour.polygonApproximation(epsilon: epsilon),
                  (6...10).contains(polygon.pointCount) else { continue }

            // Principal axis of the outline, in upright pixel-like units with y down.
            let pts = points.map { simd_float2($0.x * width, (1 - $0.y) * height) }
            let mean = pts.reduce(simd_float2(), +) / Float(pts.count)
            var sxx: Float = 0, syy: Float = 0, sxy: Float = 0
            for p in pts {
                let d = p - mean
                sxx += d.x * d.x; syy += d.y * d.y; sxy += d.x * d.y
            }
            let theta = 0.5 * atan2(2 * sxy, sxx - syy)
            let axis = simd_float2(cos(theta), sin(theta))
            let across = simd_float2(-axis.y, axis.x)

            let along = pts.map { simd_dot($0 - mean, axis) }
            let side = pts.map { simd_dot($0 - mean, across) }
            guard let lo = along.min(), let hi = along.max(), let sLo = side.min(), let sHi = side.max() else { continue }
            let length = hi - lo
            let thickness = sHi - sLo
            guard thickness > 0, (1.1...6).contains(length / thickness) else { continue }

            func spread(from: Float, to: Float) -> Float {
                var a: Float = .infinity, b: Float = -.infinity
                for (t, s) in zip(along, side) where t >= from && t <= to {
                    a = min(a, s); b = max(b, s)
                }
                return b > a ? b - a : 0
            }
            let nearLo = spread(from: lo + 0.1 * length, to: lo + 0.35 * length)
            let nearHi = spread(from: hi - 0.35 * length, to: hi - 0.1 * length)
            let wide = max(nearLo, nearHi), narrow = max(min(nearLo, nearHi), thickness * 0.05)
            guard wide > 1.6 * narrow else { continue }

            let pointing = nearHi > nearLo ? axis : -axis
            let degrees = atan2(-pointing.y, pointing.x) * 180 / .pi // y up
            arrows.append(Arrow(direction: direction(degrees), center: center))
        }
        return arrows
    }

    private static func direction(_ degrees: Float) -> String {
        switch degrees {
        case -22.5..<22.5: return "naar rechts"
        case 22.5..<67.5: return "schuin rechts vooruit"
        case 67.5..<112.5: return "rechtdoor"
        case 112.5..<157.5: return "schuin links vooruit"
        case -67.5..<(-22.5): return "schuin rechts naar beneden"
        case -112.5..<(-67.5): return "naar beneden"
        case -157.5..<(-112.5): return "schuin links naar beneden"
        default: return "naar links"
        }
    }

    private static func belongTogether(_ a: CGRect, _ b: CGRect) -> Bool {
        let lineHeight = max(a.height, b.height)
        let verticalGap = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
        let horizontalOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return verticalGap < lineHeight * 1.2 && horizontalOverlap > -lineHeight
    }
}
