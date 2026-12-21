import Vision

/// A lift button read from the camera image.
struct LiftButton {
    let floor: Int
    /// Normalized box in the upright (portrait) image, origin top-left.
    let box: CGRect
}

/// Reads lift buttons with text recognition and finds the wearer's index fingertip
/// with hand-pose detection, to guide a finger to a button.
enum LiftPanel {
    struct Reading {
        let buttons: [LiftButton]
        /// Index fingertip in the upright image, origin top-left.
        let fingertip: CGPoint?
    }

    private static let liftWords = ["lift", "elevator", "ascenseur", "aufzug"]

    /// The floor a button label stands for: "3", "-1", "0", "E" (ground floor) and similar.
    static func floor(from text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
        if ["e", "g", "o", "rc", "gv", "bg"].contains(t) { return 0 }
        guard t.count <= 3, let n = Int(t), (-5...30).contains(n) else { return nil }
        return n
    }

    /// How a floor is said: "min 1", "0", "3".
    static func spoken(_ floor: Int) -> String {
        floor < 0 ? "min \(-floor)" : "\(floor)"
    }

    /// Short labels and their boxes, splitting lines like "3 4" into separate buttons.
    private static func tokens(_ observations: [VNRecognizedTextObservation]) -> [(text: String, box: CGRect)] {
        var result: [(String, CGRect)] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.3 else { continue }
            let string = candidate.string
            var start = string.startIndex
            while start < string.endIndex {
                while start < string.endIndex, string[start] == " " { start = string.index(after: start) }
                guard start < string.endIndex else { break }
                var end = start
                while end < string.endIndex, string[end] != " " { end = string.index(after: end) }
                let range = start..<end
                let b = (try? candidate.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                result.append((String(string[range]), CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)))
                start = end
            }
        }
        return result
    }

    /// Reads the buttons in view and, if asked, where the index fingertip is. Run off the main thread.
    static func read(_ pixels: CVPixelBuffer, findFinger: Bool) -> Reading {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        text.minimumTextHeight = 0.01
        let hand = VNDetectHumanHandPoseRequest()
        hand.maximumHandCount = 1

        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:])
        do {
            try handler.perform(findFinger ? [text, hand] : [text])
        } catch {
            return Reading(buttons: [], fingertip: nil)
        }

        // One button per floor: keep the biggest label (the display above the door is smaller or far away).
        var byFloor: [Int: LiftButton] = [:]
        for token in tokens(text.results ?? []) {
            guard let floor = floor(from: token.text) else { continue }
            if let existing = byFloor[floor], existing.box.width * existing.box.height >= token.box.width * token.box.height { continue }
            byFloor[floor] = LiftButton(floor: floor, box: token.box)
        }

        var fingertip: CGPoint?
        if findFinger, let observation = hand.results?.first,
           let tip = try? observation.recognizedPoint(.indexTip), tip.confidence > 0.3 {
            fingertip = CGPoint(x: tip.location.x, y: 1 - tip.location.y)
        }
        return Reading(buttons: Array(byFloor.values), fingertip: fingertip)
    }

    /// Boxes of text that hints at a lift: floor numbers or the word "lift". Run off the main thread.
    static func liftHints(_ pixels: CVPixelBuffer) -> [CGRect] {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        text.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:])
        do {
            try handler.perform([text])
        } catch {
            return []
        }
        return tokens(text.results ?? []).compactMap { token in
            let lower = token.text.lowercased()
            let hint = floor(from: token.text) != nil || liftWords.contains { lower.contains($0) }
            return hint ? token.box : nil
        }
    }

    /// A door is taken for a lift door when it has no handle and floor numbers or the word
    /// "lift" sit next to or above it. All boxes upright, normalized.
    static func isLiftDoor(_ door: CGRect, handles: [CGRect], hints: [CGRect]) -> Bool {
        let center: (CGRect) -> CGPoint = { CGPoint(x: $0.midX, y: $0.midY) }
        guard !handles.contains(where: { door.contains(center($0)) }) else { return false }
        let around = door.insetBy(dx: -door.width * 0.6, dy: -door.height * 0.3)
        return hints.contains { around.contains(center($0)) }
    }

    /// "Liftknoppen van boven naar onder: 5 en 6, 3 en 4, 1 en 2, 0 en min 1."
    static func describe(_ buttons: [LiftButton]) -> String {
        guard !buttons.isEmpty else { return "Ik zie geen liftknoppen. Ga dichter bij het paneel staan en vraag het opnieuw." }
        let sorted = buttons.sorted { $0.box.midY < $1.box.midY }
        var rows: [[LiftButton]] = []
        for button in sorted {
            if let last = rows.last?.last, abs(last.box.midY - button.box.midY) < max(last.box.height, button.box.height) * 0.7 {
                rows[rows.count - 1].append(button)
            } else {
                rows.append([button])
            }
        }
        let spokenRows = rows.map { row in
            row.sorted { $0.box.midX < $1.box.midX }.map { spoken($0.floor) }.joined(separator: " en ")
        }
        return "Liftknoppen van boven naar onder: \(spokenRows.joined(separator: ", "))."
    }

    /// Where something sits in the image: "links boven", "midden", "rechts onder".
    static func region(of box: CGRect) -> String {
        let h = box.midX < 0.35 ? "links" : box.midX > 0.65 ? "rechts" : "midden"
        let v = box.midY < 0.35 ? "boven" : box.midY > 0.65 ? "onder" : ""
        if h == "midden", v.isEmpty { return "in het midden" }
        if h == "midden" { return v }
        return v.isEmpty ? h : "\(h) \(v)"
    }

    /// Which way to move the finger to reach the button, or nil when it is on it.
    static func instruction(finger: CGPoint, button: CGRect) -> String? {
        let dx = button.midX - finger.x
        let dy = button.midY - finger.y
        let toleranceX = max(button.width * 0.75, 0.02)
        let toleranceY = max(button.height * 0.75, 0.02)
        var parts: [String] = []
        if abs(dx) >= toleranceX {
            parts.append((abs(dx) < 0.1 ? "iets " : "") + (dx > 0 ? "naar rechts" : "naar links"))
        }
        if abs(dy) >= toleranceY {
            parts.append((abs(dy) < 0.1 ? "iets " : "") + (dy > 0 ? "lager" : "hoger"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " en ")
    }
}
