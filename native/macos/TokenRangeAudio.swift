import AVFoundation

// Small synthesized effects, no audio files, microphone, or network access.
final class TokenRangeAudio {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [AVAudioPCMBuffer] = []
    private var cursor = 0
    init() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        for kind in 0..<3 {
            let duration = kind == 2 ? 0.32 : 0.13
            let count = AVAudioFrameCount(duration * 44100)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
            buffer.frameLength = count
            for i in 0..<Int(count) {
                let t = Double(i) / 44100, decay = exp(-t * (kind == 2 ? 12 : 38))
                let noise = Double.random(in: -1...1)
                let frequency = kind == 2 ? 320 + t * 1600 : kind == 1 ? 1000 - t * 2600 : 110 - t * 300
                let wave = sin(2 * .pi * frequency * t)
                buffer.floatChannelData![0][i] = Float((wave * 0.55 + noise * (kind == 0 ? 0.45 : 0.13)) * decay * 0.18)
            }
            buffers.append(buffer)
        }
        for _ in 0..<8 {
            let player = AVAudioPlayerNode(); engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: format); players.append(player)
        }
    }
    func play(_ kind: Int) {
        if !engine.isRunning { do { try engine.start() } catch { return } }
        let player = players[cursor % players.count]; cursor += 1
        player.stop(); player.scheduleBuffer(buffers[min(2, max(0, kind))]); player.play()
    }
    func stop() { players.forEach { $0.stop() }; engine.pause() }
}
