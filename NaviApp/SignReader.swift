import ARKit
import Vision

/// A block of text that belongs together, such as one sign.
struct SignText {
    let text: String
    /// Normalized box in the upright (portrait) image, origin top-left.
    let box: CGRect
    /// World position of the sign, if it could be measured.
    var position: simd_float3?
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

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
        do {
            try handler.perform([request])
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

        return group(lines).map { sign in
            var sign = sign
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

    private static func belongTogether(_ a: CGRect, _ b: CGRect) -> Bool {
        let lineHeight = max(a.height, b.height)
        let verticalGap = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
        let horizontalOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return verticalGap < lineHeight * 1.2 && horizontalOverlap > -lineHeight
    }
}
