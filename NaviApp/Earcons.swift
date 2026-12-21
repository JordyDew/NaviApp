import AVFoundation

/// A distinct short sound per kind of warning, so it can be told apart without words.
enum Earcon: CaseIterable {
    case headHeight      // one high beep
    case nearObstacle    // one low beep
    case drop            // falling sweep
    case stairsUp        // three rising notes
    case stairsDown      // three falling notes
    case stairsUnknown   // two equal notes
    case crosswalk       // three quick clicks
    case lift            // soft two-note chime

    /// (frequency in Hz, or 0 for silence; end frequency for sweeps; seconds)
    fileprivate var notes: [(Double, Double, Double)] {
        switch self {
        case .headHeight: return [(1500, 1500, 0.07)]
        case .nearObstacle: return [(440, 440, 0.09)]
        case .drop: return [(900, 300, 0.25)]
        case .stairsUp: return [(523, 523, 0.07), (0, 0, 0.02), (659, 659, 0.07), (0, 0, 0.02), (784, 784, 0.08)]
        case .stairsDown: return [(784, 784, 0.07), (0, 0, 0.02), (659, 659, 0.07), (0, 0, 0.02), (523, 523, 0.08)]
        case .stairsUnknown: return [(659, 659, 0.07), (0, 0, 0.04), (659, 659, 0.07)]
        case .crosswalk: return [(1200, 1200, 0.03), (0, 0, 0.05), (1200, 1200, 0.03), (0, 0, 0.05), (1200, 1200, 0.03)]
        case .lift: return [(880, 880, 0.12), (1175, 1175, 0.16)]
        }
    }

    fileprivate var level: Float { self == .lift ? 0.35 : 0.6 }
}

/// Plays earcons, panned left or right by direction. Works with the ring switch on silent.
final class EarconPlayer {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [Earcon: AVAudioPCMBuffer] = [:]
    private var nextPlayer = 0
    private let sampleRate = 44_100.0

    init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        for _ in 0..<4 {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            players.append(player)
        }
        for earcon in Earcon.allCases {
            buffers[earcon] = render(earcon, format: format)
        }
    }

    private func render(_ earcon: Earcon, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let total = earcon.notes.reduce(0) { $0 + $1.2 }
        let frames = AVAudioFrameCount(total * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        var index = 0
        let fade = Int(sampleRate * 0.005)
        for (start, end, duration) in earcon.notes {
            let count = Int(duration * sampleRate)
            var phase = 0.0
            for i in 0..<count where index < Int(frames) {
                let t = Double(i) / Double(count)
                let frequency = start + (end - start) * t
                phase += 2 * .pi * frequency / sampleRate
                let envelope = Float(min(1, Double(min(i, count - i)) / Double(fade)))
                samples[index] = start == 0 ? 0 : Float(sin(phase)) * earcon.level * envelope
                index += 1
            }
        }
        while index < Int(frames) { samples[index] = 0; index += 1 }
        return buffer
    }

    /// `pan`: -1 left ... 1 right. Ignored when stereo direction is off.
    func play(_ earcon: Earcon, pan: Float = 0) {
        let settings = NaviSettings.shared
        guard settings.sounds, let buffer = buffers[earcon], !players.isEmpty else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        player.pan = settings.stereoDirection ? max(-1, min(1, pan)) : 0
        player.volume = Float(settings.soundVolume)
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }

    /// Pan for a direction in degrees (positive = right).
    static func pan(forAngle degrees: Float) -> Float {
        sin(max(-90, min(90, degrees)) * .pi / 180)
    }
}
