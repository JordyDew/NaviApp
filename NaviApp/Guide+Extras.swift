import ARKit
import UIKit
import simd

/// "Navi, beschrijf" (Claude) and "Navi, foute melding".
extension Guide {
    // MARK: - Describe and incident report

    func describeScene() {
        guard NaviSettings.shared.cloudDescriptions else {
            announce("Beschrijven via Claude staat uit. Zet het aan in de instellingen.", interrupt: true)
            return
        }
        guard APIKeyStore.key != nil else {
            announce("Er is nog geen sleutel voor Claude ingevuld in de instellingen.", interrupt: true)
            return
        }
        startCameraIfIdle(as: .reading)
        describeRequested = true
        describeAskedAt = nil
    }

    func startDescribing(_ frame: ARFrame) {
        describeRequested = false
        guard !describing, let jpeg = SceneDescriber.jpeg(from: frame.capturedImage) else { return }
        describing = true
        announce("Ik stuur een beeld naar Claude.", interrupt: true)
        SceneDescriber.describe(jpeg: jpeg) { [weak self] result in
            guard let self else { return }
            self.describing = false
            switch result {
            case .success(let text): self.announce(text, interrupt: true)
            case .failure(.noKey): self.announce("Er is geen sleutel voor Claude ingevuld.", interrupt: true)
            case .failure(.network): self.announce("Geen verbinding met Claude.", interrupt: true)
            case .failure(.refused): self.announce("Claude wou dit beeld niet beschrijven.", interrupt: true)
            case .failure(.bad(let reason)): self.announce("Beschrijven lukte niet: \(reason)", interrupt: true)
            }
            self.quietUntil = self.latestTime + 8
            if self.phase == .reading { self.finish() }
        }
    }

    func reportIncident() {
        guard NaviSettings.shared.incidentReports else {
            announce("Foute meldingen bewaren staat uit.", interrupt: true)
            return
        }
        if phase == .idle {
            // Nothing running: save the log without a picture.
            saveIncident(picture: nil)
            return
        }
        incidentRequested = true
    }

    func saveIncident(picture: Data?) {
        incidentRequested = false
        let extra = "Stand: \(phase), object: \(kind.singular), laatste melding: \(status)"
        if incidents.save(picture: picture, extra: extra) != nil {
            announce("Foute melding bewaard.", interrupt: true)
        } else {
            announce("Bewaren lukte niet.", interrupt: true)
        }
    }
}
