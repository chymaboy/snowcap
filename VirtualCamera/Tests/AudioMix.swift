import Foundation

/// Simulate the input and both output callbacks. Do not open any audio devices.
@main
struct AudioMixTest {
    private static let rate = MusicMix.songRate
    private static let epoch = 231.75
    private static let volume = 0.25

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        guard condition else {
            print("FAIL AudioMix.swift line \(line) — \(message)")
            exit(1)
        }
    }

    private static func render(_ output: MusicMix.Output, frames: Int, at time: Double) -> [Float] {
        var result = [Float](repeating: .nan, count: frames)
        output.render(into: &result, frames: frames, at: time)
        check(result.allSatisfy { $0.isFinite && abs($0) <= 1 }, "Invalid PCM")
        return result
    }

    private static func checkRouting(_ song: [Float]) {
        let track = MusicMix(song: song, epoch: epoch)
        let mic = VoiceBuffer(inputRate: rate, outputRate: rate)
        let local = MusicMix.Output(track, rate: rate)
        let remote = MusicMix.Output(track, rate: rate, voice: mic)
        let frames = 480
        let voice = [Float](repeating: 0.125, count: frames)
        for _ in 0..<4 { mic.push(voice, frames: frames) }
        check(render(remote, frames: frames, at: epoch).allSatisfy { $0 == 0 }, "Speech before start")
        mic.setEnabled(true)
        check(render(remote, frames: frames, at: epoch).allSatisfy { $0 == 0 }, "Pre-start speech retained")
        var offset = 0
        func block() -> [Float] {
            mic.push(voice, frames: frames)
            let time = epoch + Double(offset) / rate
            let headphones = render(local, frames: frames, at: time)
            let call = render(remote, frames: frames, at: time)
            for i in 0..<frames {
                check(abs(call[i] - headphones[i] - voice[i]) < 0.00001,
                      "Missing voice, duplicate voice, or different music at the two outputs")
            }
            offset += frames
            return headphones
        }

        mic.push(voice, frames: frames)
        mic.push(voice, frames: frames)
        check(block().allSatisfy { $0 == 0 }, "Mic echoed in the monitor at startup")
        track.setMusic(on: true, volume: volume)
        for _ in 0..<20 { _ = block() } // Allow the gain ramp to settle.
        var energy = 0.0
        var played = 0
        while played < song.count {
            let first = offset
            let music = block()
            for i in music.indices {
                let expected = song[(first + i) % song.count] * 0.05
                check(abs(music[i] - expected) < 0.00001, "Monitor leak, wrong gain or broken loop")
                energy += Double(music[i] * music[i])
            }
            played += frames
        }
        let db = 10 * log10(energy / Double(played))
        check((-44 ... -40).contains(db), "Default music should stay in the background")
        print(String(format: "PASS voice + music to call, music alone to monitor, loop at 25%% = %.1f dBFS RMS", db))

        track.setMusic(on: false, volume: volume)
        for _ in 0..<20 { _ = block() }
        check(block().allSatisfy { $0 == 0 }, "Music did not fade out")
        track.setMusic(on: true, volume: 0.5)
        for _ in 0..<20 { _ = block() }
        let first = offset
        for (i,sample) in block().enumerated() {
            check(abs(sample - song[(first+i) % song.count] * 0.1) < 0.00001, "Incorrect gain on resume")
        }
        print("PASS pause keeps speech, resume follows host time at the new level")
        mic.setEnabled(false)
        for _ in 0..<4 { mic.push(voice, frames: frames) }
        let time = epoch + Double(offset)/rate
        check(render(remote, frames: frames, at: time) == render(local, frames: frames, at: time),
              "Voice escaped after stop")
        mic.setEnabled(true)
        check(render(remote, frames: frames, at: time) == render(local, frames: frames, at: time),
              "Queued speech retained after stop")
        print("PASS mic closed before start, after stop and across restart")
    }

    private static func checkVoiceResampling(input: Int, output: Int) {
        let fifo = VoiceBuffer(inputRate: Double(input), outputRate: Double(output))
        fifo.setEnabled(true)
        let n = input / 100, m = output / 100
        var result = [Float](repeating: .nan, count: m)
        fifo.pull(&result, frames: m)
        check(result.allSatisfy { $0 == 0 }, "Missing input should render silence")
        func tone(_ i: Int, rate: Int) -> Float {
            Float(0.3 * sin(2 * Double.pi * 440 * Double(i) / Double(rate)))
        }
        // Include lookahead and a spare sample for rounding the callback size.
        let lead = Int(Double(input) * 0.018) + 2
        fifo.push((0..<lead).map { tone($0, rate: input) }, frames: lead)
        for block in 0..<100 {
            let start = lead + block * n
            fifo.push((start..<(start+n)).map { tone($0, rate: input) }, frames: n)
            fifo.pull(&result, frames: m)
            for i in result.indices {
                let expected = tone(block * m + i, rate: output)
                guard abs(result[i] - expected) < 0.003 else {
                    print("FAIL \(input) → \(output), block \(block) sample \(i): expected \(expected), got \(result[i])")
                    exit(1)
                }
            }
        }
        print("PASS voice \(input) → \(output) Hz across FIFO wraps")
    }

    private static func checkMonitorResampling(_ song: [Float]) {
        let track = MusicMix(song: song, epoch: epoch)
        let output = MusicMix.Output(track, rate: 44_100)
        track.setMusic(on: true, volume: volume)
        _ = render(output, frames: 8820, at: epoch)
        // Cross the last → first sample at a non-integral source position.
        let origin = Double(song.count) - 0.5
        let samples = render(output, frames: 882, at: epoch + origin / rate)
        for (i,y) in samples.enumerated() {
            let t = origin + Double(i) * rate / 44_100
            let a = song[Int(t) % song.count], b = song[(Int(t)+1) % song.count]
            let interpolated = a + (b-a) * Float(t - floor(t))
            check(abs(y - interpolated * 0.05) < 0.00001, "Monitor resampling mismatch")
        }
        print("PASS monitor resampling through fractional loop boundary")
    }

    static func main() {
        let song = JingleBells.render(sampleRate: rate)
        check(song.count > Int(rate) && song.allSatisfy { $0.isFinite && abs($0) <= 1 }, "Invalid song")
        check(abs(song[0] - song[song.count-1]) < 0.01, "Abrupt loop seam")
        checkRouting(song)
        checkMonitorResampling(song)
        checkVoiceResampling(input: 44_100, output: 48_000)
        checkVoiceResampling(input: 48_000, output: 44_100)
        checkVoiceResampling(input: 16_000, output: 48_000)
    }
}
