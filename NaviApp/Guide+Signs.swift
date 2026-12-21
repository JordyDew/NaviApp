import ARKit
import UIKit
import simd

/// Reading signs aloud, with their arrows.
extension Guide {
    /// Reads the signs in view, biggest first, with where they are.
    func readSigns() {
        guard ARWorldTrackingConfiguration.isSupported else {
            announce("Dit toestel ondersteunt geen ARKit.", interrupt: true)
            return
        }
        startCameraIfIdle(as: .reading)
        readRequested = true
        readsLiftButtons = false
        readRequestedAt = nil
        announce("Ik lees.", interrupt: true)
    }

    // MARK: - Signs

    func startReading(_ frame: ARFrame) {
        reading = true
        readRequested = false
        let pixels = frame.capturedImage
        let depth = frame.smoothedSceneDepth ?? frame.sceneDepth
        let depthMap = depth?.depthMap
        let confidence = depth?.confidenceMap
        let camera = frame.camera

        if readsLiftButtons {
            readsLiftButtons = false
            readQueue.async { [weak self] in
                let reading = LiftPanel.read(pixels, findFinger: false)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.reading = false
                    self.announce(LiftPanel.describe(reading.buttons), interrupt: true)
                    if self.phase == .reading { self.finish() }
                }
            }
            return
        }
        readQueue.async { [weak self] in
            let signs = SignReader.read(pixels, depthMap: depthMap, confidence: confidence, camera: camera)
            DispatchQueue.main.async {
                self?.reading = false
                self?.speak(signs, camera: camera)
            }
        }
    }

    func speak(_ signs: [SignText], camera: ARCamera) {
        let text: String
        if signs.isEmpty {
            text = "Ik zie geen tekst. Richt je borst naar het bordje en vraag het opnieuw."
        } else {
            text = signs.prefix(3).map { (sign: SignText) -> String in
                let arrows = sign.arrows.isEmpty ? "" : ", pijl " + sign.arrows.joined(separator: " en pijl ")
                return "Bordje \(place(of: sign, camera: camera)): \(String(sign.text.prefix(200)))\(arrows)."
            }.joined(separator: " ")
        }
        announce(text, interrupt: true)
        // Roughly how long that takes to say, so guidance does not cut it off.
        quietUntil = latestTime + Double(text.count) * 0.07
        if phase == .reading { finish() }
    }

    func place(of sign: SignText, camera: ARCamera) -> String {
        let height = sign.box.midY < 0.25 ? ", hoog" : ""
        if let position = sign.position {
            let r = Geometry.relative(position, from: camera.transform)
            return "\(Phrases.distance(r.distance)), \(Phrases.direction(r.angle))\(height)"
        }
        let side = sign.box.midX < 0.35 ? "links" : sign.box.midX > 0.65 ? "rechts" : "voor je"
        return "\(side)\(height)"
    }
}
