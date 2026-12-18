import Foundation
import os

/// Single-producer, single-consumer FIFO. Device callbacks never wait for the other clock.
final class VoiceBuffer {
    private let samples: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let ratio: Double
    private let lock = OSAllocatedUnfairLock()
    private var start = 0, count = 0
    private var fraction = 0.0
    private var primed = false
    private var enabled = false
    private let lead: Int

    init(inputRate: Double, outputRate: Double) {
        ratio = inputRate / outputRate
        capacity = max(8192, Int(inputRate / 4))
        lead = Int(inputRate * 0.018)
        samples = .allocate(capacity:capacity)
        samples.initialize(repeating:0, count:capacity)
    }
    deinit { samples.deallocate() }

    /// Keep the voice path closed until all three devices are ready. When the
    /// user stops, discard any queued speech before asynchronous AUHAL teardown.
    func setEnabled(_ value: Bool) {
        lock.withLock {
            enabled = value
            count = 0; start = 0; fraction = 0; primed = false
        }
    }

    func push(_ input: UnsafePointer<Float>, frames: Int) {
        guard frames > 0, frames <= capacity, lock.lockIfAvailable() else { return }
        defer { lock.unlock() }
        guard enabled else { return }
        if count + frames > capacity {
            // Recover from a suspended device without replaying old speech.
            count = 0; start = 0; fraction = 0; primed = false
        }
        let offset = (start + count) % capacity
        let n = min(frames, capacity - offset)
        samples.advanced(by:offset).update(from:input, count:n)
        if n < frames { samples.update(from:input.advanced(by:n), count:frames-n) }
        count += frames
    }

    /// Interpolate between input samples at the output rate. Correct small clock drift
    /// gradually, without changing either device's nominal sample rate.
    func pull(_ output: UnsafeMutablePointer<Float>, frames: Int) {
        output.update(repeating:0, count:frames)
        guard lock.lockIfAvailable() else { return }
        defer { lock.unlock() }
        guard enabled else { return }
        let target = Int(ceil(Double(frames) * ratio)) + lead + 1
        if !primed {
            guard count >= min(target, capacity) else { return }
            primed = true
        }
        let drift = max(-0.002, min(0.002, Double(count-target) / Double(capacity) * 0.01))
        let step = ratio * (1 + drift)
        for i in 0..<frames {
            let advance = Int(fraction + step)
            guard count >= 2, count >= advance else { primed = false; break }
            let a = samples[start], b = samples[(start+1) % capacity]
            output[i] = a + Float(fraction) * (b-a)
            fraction = fraction + step - Double(advance)
            start = (start + advance) % capacity
            count -= advance
        }
    }
}

/// One immutable loop for both destinations. The monitor has no voice input.
final class MusicMix {
    static let songRate = 48_000.0
    final class Output {
        private let track: MusicMix
        private let rate: Double
        private let voice: VoiceBuffer?
        private var level: Float = 0
        private var target: Float = 0
        init(_ track: MusicMix, rate: Double, voice: VoiceBuffer? = nil) {
            self.track = track; self.rate = rate; self.voice = voice
        }
        /// Both outputs reference the same monotonic clock, even across a pause.
        func render(into out: UnsafeMutablePointer<Float>, frames: Int, at time: Double) {
            if let voice { voice.pull(out, frames:frames) }
            else { out.update(repeating:0, count:frames) }
            if let gain = track.gain.withLockIfAvailable({ $0 }) { target = gain }
            if target == 0 && level == 0 { return }
            let scale = MusicMix.songRate / rate
            let length = Double(track.song.count)
            var cursor = (max(0,time-track.epoch) * MusicMix.songRate).truncatingRemainder(dividingBy:length)
            let ramp = Float(1 - exp(-1 / (0.012 * rate)))
            track.song.withUnsafeBufferPointer { data in
                for i in 0..<frames {
                    let p = Int(cursor)
                    let a = data[p], b = data[p+1 == data.count ? 0 : p+1]
                    let music = a + (b-a) * Float(cursor-Double(p))
                    level += (target-level) * ramp
                    let mixed = out[i] + music * level
                    out[i] = min(1,max(-1,mixed))
                    cursor += scale
                    if cursor >= length { cursor -= length }
                }
            }
            if target == 0 && level < 0.000001 { level = 0 }
        }
    }

    private let song: [Float]
    private let epoch: Double
    private let gain = OSAllocatedUnfairLock(initialState:Float(0))

    init(song: [Float], epoch: Double) {
        precondition(song.count > 16)
        self.song = song
        self.epoch = epoch
    }
    func setMusic(on: Bool, volume: Double) {
        // At the default 25%, a loop with RMS 0.16 sits near -42 dBFS.
        gain.withLock { $0 = on ? Float(min(1,max(0,volume))) * 0.2 : 0 }
    }
}
