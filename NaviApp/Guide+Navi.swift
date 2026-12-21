import ARKit
import UIKit
import simd

/// Navi mode: voice commands, the continuous look-around, obstacle sounds and the battery.
extension Guide {
    // MARK: - Navi mode

    func toggleNaviMode() { setNaviMode(!naviMode) }

    func setNaviMode(_ on: Bool) {
        if on {
            guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
                announce("Navi heeft een iPhone met LiDAR nodig.", interrupt: true)
                return
            }
            naviMode = true
            watchMode = true
            warnedBattery = false
            patrol.reset()
            UIDevice.current.isBatteryMonitoringEnabled = true
            startCameraIfIdle(as: .watching)
            UIApplication.shared.isIdleTimerDisabled = true
            let wake = NaviSettings.shared.wakeWord
            if NaviSettings.shared.listenForWakeWord {
                listener.start()
                announce("Navi aan. Zeg \(wake) en dan wat je wil.", interrupt: true)
            } else {
                announce("Navi aan. Tik twee keer met twee vingers om iets te vragen.", interrupt: true)
            }
        } else {
            naviMode = false
            watchMode = false
            listener.stop()
            UIDevice.current.isBatteryMonitoringEnabled = false
            finish()
            announce("Navi uit.", interrupt: true)
        }
    }

    /// "Ja?", then listens for one command and turns the microphone off again.
    /// Triggered by VoiceOver's two-finger double tap or the Opdrachten action.
    func listenOnce() {
        guard !listener.isRunning else {
            announce("Ik luister al. Zeg \(NaviSettings.shared.wakeWord) en dan wat je wil.", interrupt: true)
            return
        }
        announce("Ja?", interrupt: true)
        // Let "Ja?" finish before the microphone changes the audio.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.listener.listenOnce()
        }
    }

    /// Starts or stops listening when the setting changes while Navi mode is on.
    func listeningSettingChanged() {
        guard naviMode else { return }
        if NaviSettings.shared.listenForWakeWord { listener.start() } else { listener.stop() }
    }

    func handle(_ command: VoiceCommand) {
        incidents.record("Gehoord: \(command)")
        switch command {
        case .find(let kind): startSearch(kind)
        case .next: next()
        case .whereIsIt: repeatStatus()
        case .readSign: readSigns()
        case .liftButtons: startPanel()
        case .liftButton(let floor): findLiftButton(floor)
        case .detour: findDetour()
        case .describe: describeScene()
        case .incident: reportIncident()
        case .saver:
            NaviSettings.shared.saverMode.toggle()
            announce(NaviSettings.shared.saverMode ? "Spaarstand aan." : "Spaarstand uit.", interrupt: true)
        case .watch: toggleWatchMode()
        case .stop: stop()
        case .naviOff: setNaviMode(false)
        case .unknown: announce("Dat begreep ik niet.", interrupt: true)
        }
    }

    func sideWord(_ angle: Float) -> String {
        abs(angle) < 20 ? "voor je" : angle < 0 ? "links" : "rechts"
    }

    func patrolItem(_ item: Patrol.Item) {
        guard let camera = latestCamera else { return }
        let r = Geometry.relative(item.position, from: camera.transform)
        let pan = EarconPlayer.pan(forAngle: r.angle)
        var words: String
        var urgent = false
        switch item.kind {
        case .stairs:
            let h = item.height ?? 0
            earcons.play(h > 0.15 ? .stairsUp : h < -0.15 ? .stairsDown : .stairsUnknown, pan: pan)
            words = (item.doubtful ? "Mogelijk trap" : "Trap") + (h > 0.15 ? " omhoog" : h < -0.15 ? " omlaag" : "")
            urgent = h < -0.15
        case .crosswalk:
            earcons.play(.crosswalk, pan: pan)
            words = "Zebrapad"
        case .lift:
            earcons.play(.lift, pan: pan)
            words = "Lift"
        }
        words += ", \(sideWord(r.angle)), \(Phrases.distance(r.distance))"
        incidents.record("Gemeld: \(words)")
        if NaviSettings.shared.wordWithSound {
            say(words + ".", interrupt: urgent)
        }
    }

    func obstacleAlert(_ alert: ObstacleWatcher.Alert, angle: Float, distance: Float) {
        incidents.record("Obstakel: \(alert), \(Phrases.distance(distance)), \(sideWord(angle))")
        // The sound says enough for obstacles; a drop is worth a word.
        if alert == .drop, NaviSettings.shared.wordWithSound {
            say("Opgelet, rand naar beneden, \(sideWord(angle)).", interrupt: true)
        }
    }

    var obstacleOptions: ObstacleWatcher.Options {
        let settings = NaviSettings.shared
        if naviMode {
            return ObstacleWatcher.Options(headHeight: settings.announceHeadHeight,
                                           near: settings.announceNearObstacles,
                                           drop: settings.announceDrops)
        }
        return ObstacleWatcher.Options(headHeight: true, near: false, drop: false)
    }

    func checkBattery(now: TimeInterval) {
        guard naviMode, now - lastBatteryCheck >= 30 else { return }
        lastBatteryCheck = now
        let settings = NaviSettings.shared
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return }
        if level > Float(settings.batteryWarningLevel) + 0.05 { warnedBattery = false }
        if !warnedBattery, level <= Float(settings.batteryWarningLevel), !settings.saverMode {
            warnedBattery = true
            let wake = settings.wakeWord
            announce("Batterij \(Int(level * 100)) procent. Zeg \(wake) zuinig voor de spaarstand.", interrupt: true)
        }
    }
}
