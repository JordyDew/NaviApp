import AVFoundation
import Speech

/// Something the wearer can say after the wake word.
enum VoiceCommand: Equatable {
    case find(ObjectKind)
    case next
    case whereIsIt
    case readSign
    case liftButtons
    case liftButton(Int)
    case detour
    case describe
    case incident
    case saver
    case watch
    case stop
    case naviOff
    case unknown(String)

    /// Turns what was said after the wake word into a command.
    static func parse(_ raw: String) -> VoiceCommand? {
        let text = raw.lowercased()
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        if has("navi uit", "stop met luisteren", "slaap", "uitzetten") || text == "uit" { return .naviOff }
        if has("foute melding", "fout gemeld", "verkeerde melding") { return .incident }
        if has("beschrijf", "wat zie je", "wat is er") { return .describe }
        if has("knoppen") { return .liftButtons }
        if has("knop") {
            if let floor = floorNumber(in: text) { return .liftButton(floor) }
            return .liftButtons
        }
        if has("omweg", "rond", "erlangs") { return .detour }
        if has("lees", "bordje", "bord") { return .readSign }
        if has("volgende", "een andere", "nog een") { return .next }
        if has("zuinig", "spaarstand", "batterij sparen") { return .saver }
        if has("obstakelwacht") { return .watch }
        if let kind = objectKind(in: text) { return .find(kind) }
        if has("waar is het", "waar", "hoe ver", "herhaal") { return .whereIsIt }
        if has("stop", "stoppen", "annuleer") { return .stop }
        return .unknown(raw)
    }

    private static func objectKind(in text: String) -> ObjectKind? {
        // Order matters: "roltrap" contains "trap", "liftknop" is handled before.
        let table: [(ObjectKind, [String])] = [
            (.escalator, ["roltrap"]),
            (.stairs, ["trap"]),
            (.crosswalk, ["zebrapad", "oversteekplaats", "oversteek"]),
            (.elevator, ["lift"]),
            (.door, ["deur", "uitgang", "ingang"]),
            (.seat, ["zitplaats", "stoel", "bank", "plaats om te zitten"]),
            (.trashBin, ["vuilbak", "vuilnisbak", "prullenbak", "afvalbak"]),
        ]
        for (kind, words) in table where words.contains(where: { text.contains($0) }) {
            return kind
        }
        return nil
    }

    private static func floorNumber(in text: String) -> Int? {
        let words = text.split(separator: " ").map(String.init)
        let named: [String: Int] = [
            "nul": 0, "gelijkvloers": 0, "begane": 0, "een": 1, "één": 1, "eerste": 1, "twee": 2, "tweede": 2,
            "drie": 3, "derde": 3, "vier": 4, "vierde": 4, "vijf": 5, "vijfde": 5, "zes": 6, "zesde": 6,
            "zeven": 7, "zevende": 7, "acht": 8, "achtste": 8, "negen": 9, "negende": 9, "tien": 10, "tiende": 10,
        ]
        guard let k = words.firstIndex(where: { $0.hasPrefix("knop") }) else { return nil }
        var negative = false
        for word in words[(k + 1)...] {
            if word == "min" || word == "-" { negative = true; continue }
            if let n = Int(word.replacingOccurrences(of: "−", with: "-")) { return negative ? -abs(n) : n }
            if let n = named[word] { return negative ? -n : n }
        }
        return nil
    }
}

/// Listens continuously, on the device, for "<wake word> <command>" without Siri.
/// Only runs while Navi mode is on and the app is open.
final class VoiceCommandListener {
    var onCommand: ((VoiceCommand) -> Void)?
    /// Called once when listening cannot start, with the reason to say.
    var onUnavailable: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "nl-BE")) ?? SFSpeechRecognizer(locale: Locale(identifier: "nl-NL"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var running = false
    private var handledUpTo = 0
    private var pending: (text: String, at: Date)?
    private var settleTimer: Timer?
    private var restartTimer: Timer?
    /// Listening for one command only, without the wake word, then the microphone goes off.
    private var oneShot = false
    private var oneShotTimer: Timer?

    /// Called when a one-command listen ends without hearing anything.
    var onNothingHeard: (() -> Void)?

    var isRunning: Bool { running }

    /// Listens continuously for "<wake word> <command>".
    func start() {
        guard !running else { return }
        withPermission { [weak self] in
            guard let self else { return }
            self.oneShot = false
            self.running = true
            self.beginSession()
        }
    }

    /// Listens for one command (no wake word needed), then turns the microphone off,
    /// so VoiceOver is not affected the rest of the time.
    func listenOnce(timeout: TimeInterval = 7) {
        guard !running else { return }
        withPermission { [weak self] in
            guard let self else { return }
            self.oneShot = true
            self.running = true
            self.beginSession()
            self.oneShotTimer?.invalidate()
            self.oneShotTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
                self?.finishOneShot()
            }
        }
    }

    private func withPermission(_ then: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                guard status == .authorized else {
                    self.onUnavailable?("Ik mag de spraakherkenning niet gebruiken. Zet ze aan bij Instellingen, NaviApp.")
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard granted else {
                            self.onUnavailable?("Ik mag de microfoon niet gebruiken. Zet ze aan bij Instellingen, NaviApp.")
                            return
                        }
                        then()
                    }
                }
            }
        }
    }

    func stop() {
        running = false
        oneShot = false
        settleTimer?.invalidate()
        restartTimer?.invalidate()
        oneShotTimer?.invalidate()
        endSession()
        AudioSetup.apply(listening: false)
    }

    private func beginSession() {
        guard running, let recognizer, recognizer.isAvailable else {
            onUnavailable?("Spraakherkenning is nu niet beschikbaar.")
            running = false
            return
        }
        AudioSetup.apply(listening: true)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.taskHint = .confirmation
        self.request = request
        handledUpTo = 0
        pending = nil

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            onUnavailable?("De microfoon kan niet starten.")
            running = false
            return
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                if let result {
                    self.heard(result.bestTranscription.formattedString, final: result.isFinal)
                }
                if error != nil || (result?.isFinal ?? false) {
                    if self.oneShot { self.finishOneShot() } else { self.restart() }
                }
            }
        }

        // Recognition tasks are limited to about a minute: start a fresh one regularly.
        restartTimer?.invalidate()
        guard !oneShot else { return }
        restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
            self?.restart()
        }
    }

    private func endSession() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    private func restart() {
        guard running else { return }
        endSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.beginSession()
        }
    }

    /// Finds "<wake word> ..." in the running transcript and waits for a short pause
    /// before acting, so the whole command is heard.
    private func heard(_ transcript: String, final: Bool) {
        let wake = NaviSettings.shared.wakeWord.lowercased().trimmingCharacters(in: .whitespaces)
        let lower = transcript.lowercased()
        guard lower.count > handledUpTo else { return }
        let fresh = String(lower.dropFirst(handledUpTo))
        // The recognizer often writes "Navi" as "navy" or "navie": accept those too.
        let variants = wake == "navi" ? [wake, "navy", "navie", "nafi", "nevi", "nabi"] : [wake]
        let wakeRange = wake.isEmpty ? nil : variants
            .compactMap({ fresh.range(of: $0, options: .backwards) })
            .max(by: { $0.upperBound < $1.upperBound })
        let command: String
        if let wakeRange {
            command = String(fresh[wakeRange.upperBound...])
        } else if oneShot {
            command = fresh // asked by gesture: no wake word needed
        } else {
            return
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        pending = (trimmed, Date())
        settleTimer?.invalidate()
        if final {
            fire(transcriptLength: lower.count)
        } else {
            settleTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
                self?.fire(transcriptLength: lower.count)
            }
        }
    }

    private func fire(transcriptLength: Int) {
        guard let pending else { return }
        self.pending = nil
        handledUpTo = transcriptLength
        if oneShot { stop() }
        if let command = VoiceCommand.parse(pending.text) {
            onCommand?(command)
        }
    }

    /// Ends a one-command listen: acts on what was heard, if anything.
    private func finishOneShot() {
        guard oneShot, running else { return }
        if pending != nil {
            fire(transcriptLength: 0)
        } else {
            stop()
            onNothingHeard?()
        }
    }
}
