import CoreML
import Vision

struct Detection {
    let label: String
    let confidence: Float
    /// Normalized box in the upright (portrait) image, origin top-left.
    let box: CGRect
}

/// Supplies the optional threshold inputs of the Ultralytics NMS pipeline.
private final class ThresholdProvider: MLFeatureProvider {
    var featureNames: Set<String> { ["iouThreshold", "confidenceThreshold"] }

    func featureValue(for featureName: String) -> MLFeatureValue? {
        switch featureName {
        case "iouThreshold": return MLFeatureValue(double: 0.45)
        case "confidenceThreshold": return MLFeatureValue(double: 0.25)
        default: return nil
        }
    }
}

/// Runs the bundled YOLO model on camera frames. Use from one serial queue only.
final class Detector {
    private let request: VNCoreMLRequest

    init?() {
        guard let url = Bundle.main.url(forResource: "NaviDetector", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: config),
              let visionModel = try? VNCoreMLModel(for: model) else { return nil }
        if model.modelDescription.inputDescriptionsByName["iouThreshold"] != nil {
            visionModel.featureProvider = ThresholdProvider()
        }
        request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFill
    }

    /// The phone is worn upright (portrait), so the landscape sensor image is rotated `.right`.
    func detect(_ pixelBuffer: CVPixelBuffer) -> [Detection] {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = request.results as? [VNRecognizedObjectObservation] ?? []
        return observations.compactMap { observation in
            guard let top = observation.labels.first else { return nil }
            let b = observation.boundingBox // origin bottom-left
            return Detection(
                label: top.identifier.lowercased(),
                confidence: top.confidence,
                box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            )
        }
    }
}
