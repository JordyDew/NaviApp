import ARKit
import UIKit
import simd

/// Lift buttons: reading them, naming the one under the finger, and guiding a finger to one.
extension Guide {
    /// Reads the lift buttons in view, top to bottom.
    func readLiftButtons() {
        readSigns()
        readsLiftButtons = true
    }

    /// Guides the index finger to the button for `floor`.
    func findLiftButton(_ floor: Int) {
        guard ARWorldTrackingConfiguration.isSupported else {
            announce("Dit toestel ondersteunt geen ARKit.", interrupt: true)
            return
        }
        startCameraIfIdle()
        detour = nil
        targetID = nil
        phase = .button
        buttonFloor = floor
        buttonStart = nil
        saidButtonMissing = false
        lastButtonSpeech = 0
        UIApplication.shared.isIdleTimerDisabled = true
        announce("Ik zoek knop \(LiftPanel.spoken(floor)). Richt je borst naar het paneel.", interrupt: true)
    }

    // MARK: - Lift panel

    /// "Navi, knoppen": reads the buttons, then names the button under the finger.
    func startPanel() {
        guard NaviSettings.shared.nameButtonUnderFinger else {
            readLiftButtons()
            return
        }
        guard ARWorldTrackingConfiguration.isSupported else { return }
        startCameraIfIdle()
        detour = nil
        targetID = nil
        phase = .panel
        panelDescribed = false
        lastPanelFloor = nil
        lastFingerSeen = latestTime
        buttonStart = nil
        UIApplication.shared.isIdleTimerDisabled = true
        announce("Knoppen. Richt je borst naar het paneel.", interrupt: true)
    }

    func updatePanel(_ frame: ARFrame, now: TimeInterval) {
        if buttonStart == nil { buttonStart = now; lastFingerSeen = now }
        guard !buttonBusy, now - lastButtonRun >= 0.25 else { return }
        buttonBusy = true
        lastButtonRun = now
        let pixels = frame.capturedImage
        readQueue.async { [weak self] in
            let reading = LiftPanel.read(pixels, findFinger: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.buttonBusy = false
                guard self.phase == .panel else { return }
                self.handlePanel(reading, now: now)
            }
        }
    }

    func handlePanel(_ reading: LiftPanel.Reading, now: TimeInterval) {
        if !panelDescribed, reading.buttons.count >= 2 {
            panelDescribed = true
            announce(LiftPanel.describe(reading.buttons) + " Breng je vinger naar het paneel.", interrupt: true)
            lastFingerSeen = now
            return
        }
        if let finger = reading.fingertip {
            lastFingerSeen = now
            let under = reading.buttons
                .filter { $0.box.insetBy(dx: -$0.box.width * 0.6, dy: -$0.box.height * 0.6).contains(finger) }
                .min { hypot($0.box.midX - finger.x, $0.box.midY - finger.y) < hypot($1.box.midX - finger.x, $1.box.midY - finger.y) }
            if let under, under.floor != lastPanelFloor {
                lastPanelFloor = under.floor
                say(LiftPanel.spoken(under.floor), interrupt: true)
            }
        } else if now - lastFingerSeen > 60 {
            finish()
            announce("Knoppen gestopt.", interrupt: true)
        } else if !panelDescribed, now - (buttonStart ?? now) > 8 {
            panelDescribed = true
            announce("Ik zie geen liftknoppen. Ga dichter bij het paneel staan.", interrupt: true)
        }
    }

    // MARK: - Lift buttons

    func updateButton(_ frame: ARFrame, now: TimeInterval) {
        if buttonStart == nil { buttonStart = now }
        guard !buttonBusy, now - lastButtonRun >= 0.3 else { return }
        buttonBusy = true
        lastButtonRun = now
        let pixels = frame.capturedImage
        let floor = buttonFloor
        readQueue.async { [weak self] in
            let reading = LiftPanel.read(pixels, findFinger: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.buttonBusy = false
                guard self.phase == .button, self.buttonFloor == floor else { return }
                self.handleButton(reading, now: now)
            }
        }
    }

    func handleButton(_ reading: LiftPanel.Reading, now: TimeInterval) {
        let name = "knop \(LiftPanel.spoken(buttonFloor))"
        guard let button = reading.buttons.first(where: { $0.floor == buttonFloor }) else {
            let elapsed = now - (buttonStart ?? now)
            if elapsed > 40 {
                finish()
                announce("Ik heb \(name) niet gevonden.", interrupt: true)
            } else if elapsed > 8, !saidButtonMissing {
                saidButtonMissing = true
                announce("Ik zie \(name) nog niet. Ga dichter bij het paneel staan.", interrupt: true)
            }
            return
        }

        guard let finger = reading.fingertip else {
            if now - lastButtonSpeech >= 3 {
                lastButtonSpeech = now
                announce("\(name.prefix(1).uppercased() + name.dropFirst()) zit \(LiftPanel.region(of: button.box)). Breng je wijsvinger naar het paneel.")
            }
            return
        }

        guard let move = LiftPanel.instruction(finger: finger, button: button.box) else {
            finish()
            announce("Je vinger staat op \(name). Druk.", interrupt: true)
            return
        }
        guard now - lastButtonSpeech >= 1, !speaker.isSpeaking else { return }
        lastButtonSpeech = now
        say(move, interrupt: false)
    }
}
