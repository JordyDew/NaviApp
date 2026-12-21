import CoreVideo
import Vision

/// Measures how the steps inside a stairs box move between two frames, to tell an
/// escalator from fixed stairs and which way it runs. The wearer's own movement is
/// removed by subtracting the motion in a ring around the box.
enum StepMotion {
    /// Flip this if escalators are reported the wrong way round on the device: the sign
    /// convention of Vision's optical flow has not been checked on a real escalator yet.
    static let flowSign: Float = 1

    /// Upward motion in the upright image, as a share of the box height per frame pair.
    /// Positive: the steps move up in the image, which is away from the wearer.
    /// Run off the main thread.
    static func verticalMotion(previous: CVPixelBuffer, current: CVPixelBuffer, uprightBox: CGRect) -> Float? {
        // Work in the native (landscape) image; upright "up" is native -x.
        let inner = Geometry.nativeRect(fromUpright: uprightBox)
        let outer = inner.insetBy(dx: -inner.width * 0.3, dy: -inner.height * 0.3)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !outer.isNull, outer.width > 0.02, outer.height > 0.02 else { return nil }

        let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: current, options: [:])
        request.computationAccuracy = .low
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        // Vision's region of interest has its origin bottom-left.
        request.regionOfInterest = CGRect(x: outer.minX, y: 1 - outer.maxY, width: outer.width, height: outer.height)

        let handler = VNImageRequestHandler(cvPixelBuffer: previous, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let flow = (request.results?.first as? VNPixelBufferObservation)?.pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(flow, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(flow, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(flow) else { return nil }
        let width = CVPixelBufferGetWidth(flow)
        let height = CVPixelBufferGetHeight(flow)
        let rowBytes = CVPixelBufferGetBytesPerRow(flow)
        guard width > 4, height > 4 else { return nil }

        var insideSum: Float = 0, insideCount: Float = 0
        var ringSum: Float = 0, ringCount: Float = 0
        for y in stride(from: 0, to: height, by: 2) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            let ny = outer.minY + (CGFloat(y) + 0.5) / CGFloat(height) * outer.height
            for x in stride(from: 0, to: width, by: 2) {
                let dx = row[x * 2]
                guard dx.isFinite else { continue }
                let nx = outer.minX + (CGFloat(x) + 0.5) / CGFloat(width) * outer.width
                if inner.contains(CGPoint(x: nx, y: ny)) {
                    insideSum += dx
                    insideCount += 1
                } else {
                    ringSum += dx
                    ringCount += 1
                }
            }
        }
        guard insideCount > 20, ringCount > 20 else { return nil }
        let relative = insideSum / insideCount - ringSum / ringCount
        // Box height in the upright image = box width in the native image, in flow pixels.
        let boxPixels = Float(inner.width / outer.width) * Float(width)
        guard boxPixels > 1 else { return nil }
        return flowSign * -relative / boxPixels
    }
}
