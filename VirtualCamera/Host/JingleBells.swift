import Foundation

/// A small instrumental arrangement of J. Pierpont's Jingle Bells (1857).
/// Render once, off the audio thread. No samples, sound bank or file I/O.
enum JingleBells {
    // Eighth notes in C, transposed to D below. Zero is a held note or rest.
    // Refrain first, a quieter two-bar turnaround, then the verse.
    private static let tune = [
        64,64,64, 0,64,64,64, 0,   64,67,60,62,64, 0, 0, 0,
        65,65,65,65,65,64,64,64,   64,62,62,64,62, 0,67, 0,
        64,64,64, 0,64,64,64, 0,   64,67,60,62,64, 0, 0, 0,
        65,65,65,65,65,64,64,64,   67,67,65,62,60, 0, 0, 0,
         0, 0,76,72,69, 0,66, 0,    0, 0,69,65,62, 0, 0, 0,
        55,64,62,60,55, 0, 0,55,   55,64,62,60,57, 0, 0, 0,
        57,65,64,62,59, 0, 0,67,   67,65,62,64,60, 0, 0, 0,
        55,64,62,60,55, 0, 0, 0,   55,64,62,60,57, 0, 0,57,
        57,65,64,62,67,67,67,67,   69,67,65,62,60, 0,67, 0
    ]

    // Two beats per chord. MIDI bass pitch and three close upper voices.
    private static let harmony: [(Int, [Int])] = [
        (36,[52,55,57]), (43,[52,55,60]), (36,[52,55,60]), (40,[48,55,58]),
        (41,[48,53,57]), (40,[48,55,60]), (38,[53,57,60]), (43,[50,53,59]),
        (36,[52,55,60]), (45,[48,52,55]), (43,[52,55,60]), (40,[48,55,58]),
        (41,[50,53,57]), (40,[48,55,60]), (43,[50,53,59]), (36,[52,55,57]),
        (45,[48,52,55]), (38,[48,54,57]), (38,[48,53,57]), (43,[50,53,59]),
        (36,[52,55,60]), (40,[50,55,59]), (36,[52,55,60]), (41,[48,53,57]),
        (38,[53,57,60]), (43,[50,53,59]), (43,[53,55,59]), (36,[52,55,60]),
        (36,[52,55,60]), (40,[50,55,59]), (36,[52,55,60]), (41,[48,53,57]),
        (38,[53,57,60]), (43,[50,53,57]), (43,[50,53,59]), (36,[52,55,57])
    ]

    // Partial frequency relative to pitch, strength and decay time in seconds.
    // The short upper partials give each strike a soft, woolly attack.
    private typealias Partial = (ratio: Double, gain: Double, decay: Double)
    private static let keys: [Partial] = [
        (1,0.65,0.59), (1.002,0.34,0.43), (2.001,0.31,0.20),
        (3.003,0.16,0.12), (4.009,0.08,0.10), (6.02,0.05,0.042)
    ]
    private static let celesta: [Partial] = [
        (1,1,0.32), (2.012,0.21,0.16), (2.72,0.18,0.083), (5.39,0.06,0.04)
    ]
    private static let bass: [Partial] = [
        (1,1,0.42), (2,0.64,0.30), (3,0.26,0.18), (4,0.10,0.09)
    ]
    private static let sleigh: [Partial] = [
        (1,0.8,0.039), (1.106,0.7,0.046), (1.31,0.5,0.052),
        (1.64,0.65,0.028), (1.87,0.5,0.033), (2.18,0.5,0.024)
    ]

    /// Mono floating-point PCM. Note releases and room reflections wrap across
    /// the loop boundary. The caller fades the transport in and out.
    static func render(sampleRate: Double) -> [Float] {
        guard sampleRate.isFinite, (8_000...192_000).contains(sampleRate) else { return [] }
        let eighth = 30.0 / 100.0
        let count = Int((Double(tune.count) * eighth * sampleRate).rounded())
        var track = [Float](repeating: 0, count: count)

        func play(_ partials: [Partial], pitch: Int, at: Double, length: Double,
                  gain: Double, attack: Double = 0.006, release: Double = 0.13) {
            let frequency = 440 * exp2(Double(pitch + 2 - 69) / 12)
            let start = Int((at * sampleRate).rounded()) % count
            let n = Int(((length + release) * sampleRate).rounded())
            var note = [Float](repeating: 0, count: n)
            // A damped resonator per partial, with trig only at note onset.
            for p in partials where p.ratio * frequency < 0.47 * sampleRate {
                let omega = 2 * Double.pi * p.ratio * frequency / sampleRate
                let radius = exp(-1 / (sampleRate * p.decay))
                let a = 2 * radius * cos(omega), b = radius * radius
                var previous = -p.gain * sin(omega) / radius, current = 0.0
                for i in note.indices {
                    note[i] += Float(current)
                    (previous, current) = (current, a * current - b * previous)
                }
            }
            let up = 1 / (attack * sampleRate), down = 1 / (release * sampleRate)
            var dst = start
            for i in note.indices {
                let t = min(1, Double(i) * up, Double(n - i - 1) * down)
                track[dst] += note[i] * Float(gain * t * t * (3 - 2 * t))
                dst += 1
                if dst == count { dst = 0 }
            }
        }

        let accents = [1.0,0.75,0.91,0.73,0.96,0.77,0.88,0.68]
        for (i,pitch) in tune.enumerated() where pitch != 0 {
            let bar = i / 8, beat = i % 8
            let turn = (8...9).contains(bar)
            let pickup = (bar == 2 || bar == 6) && beat == 7
            let delay = pickup ? 0.44 : (beat.isMultiple(of:2) ? 0.0 : 0.07)
            let time = (Double(i) + delay) * eighth
            var slots = 1
            while slots < 4, i+slots < tune.count, tune[i+slots] == 0 { slots += 1 }
            let length = (Double(slots) - delay) * eighth
            let level = accents[beat] * (turn ? 0.48 : 0.95)
            play(keys, pitch:pitch, at:time, length:length * 0.83, gain:level)
            play(celesta, pitch:pitch+12, at:time+0.009, length:length+0.19,
                 gain:level * (bar < 8 ? 0.42 : 0.24), attack:0.003, release:0.32)
        }
        for (i,(root,chord)) in harmony.enumerated() {
            let time = Double(i * 4) * eighth
            let downbeat = i.isMultiple(of:2)
            play(bass, pitch:root, at:time, length:0.73, gain:downbeat ? 0.56 : 0.46, attack:0.012)
            let picked = (16...27).contains(i)
            for (voice,pitch) in chord.enumerated() {
                let offset = picked ? Double(voice+1) * eighth : 2 * eighth + Double(voice) * 0.017
                play(keys, pitch:pitch, at:time+offset, length:picked ? 0.54 : 0.38, gain:0.27, attack:0.014)
            }
            if !picked {
                let hit = time + 2 * eighth
                play(sleigh, pitch:95, at:hit, length:0.14, gain:0.038, attack:0.002, release:0.08)
                play(sleigh, pitch:97, at:hit+0.023, length:0.12, gain:0.022, attack:0.002, release:0.08)
            }
        }
        // A small room, with diffuse reflections on either side of the beat.
        let dry = track
        for (time,gain) in [(0.029,0.10),(0.047,-0.073),(0.071,0.063),(0.113,0.052),
                            (0.157,-0.045),(0.223,0.037),(0.311,-0.026),(0.423,0.015)] {
            var src = count - Int(time * sampleRate)
            for i in track.indices {
                track[i] += dry[src] * Float(gain)
                src += 1
                if src == count { src = 0 }
            }
        }
        let peak = track.reduce(Float.zero) { max($0, abs($1)) }
        let gain: Float = 0.8 / max(peak, 0.001)
        for i in track.indices { track[i] *= gain }
        return track
    }
}
