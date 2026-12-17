import Accelerate
import CoreVideo
import Foundation

/// Called from the serial capture queue. Vision can hold one input, never a queue of frames.
final class FaceTracking {
    private struct Sample {
        let time: Double
        let pose: SIMD4<Double> // x, y, width in normalized coordinates, tilt in radians

        init?(_ values: [String:Double]?, time: Double) {
            guard let values, let x = values["x"], let y = values["y"],
                  let width = values["width"], let angle = values["angle"] else { return nil }
            self.time = time
            pose = SIMD4(x, y, width, angle)
        }
    }

    // Only the worker touches the Vision request and its reusable analysis buffer.
    private let worker = DispatchQueue(label: "local.snowcap.vision", qos: .userInitiated)
    private let tracker = Tracker()
    private var reduced: CVPixelBuffer?

    // Lock only the handoff. No pixel operations or Vision calls inside the lock.
    private let lock = NSLock()
    private var generation = 0
    private var busy = false
    private var result: Sample?
    private var misses = 0

    // Capture queue only.
    private var lastRequest = -1.0
    private var lastDraw = -1.0
    private var lastMotion = -1.0
    private var previous: Sample?
    private var drawn: SIMD4<Double>?
    private var speed = SIMD4<Double>.zero
    var trackedAt: Double? { previous?.time }

    func reset() {
        lock.withLock {
            generation += 1
            result = nil
            misses = 0
        }
        lastRequest = -1
        clearPose()
    }

    private func clearPose() {
        previous = nil
        drawn = nil
        speed = .zero
        lastMotion = -1
    }

    func update(_ input: CVPixelBuffer, now: Double) -> [String:Double]? {
        let latest = lock.withLock { result }
        let pose = interpolate(latest, now: now)
        // At 30 fps, analyze every other frame at rest and every available frame in motion.
        let interval = now - lastMotion < 0.18 ? 0.026 : 0.05
        guard now - lastRequest >= interval else { return pose }
        let request: (id: Int, full: Bool)? = lock.withLock {
            guard !busy else { return nil }
            busy = true
            // Recheck at native resolution for distant faces and after repeated misses.
            let distant = misses == 0 && (result?.pose.z ?? 1) * 640 < 65
            return (generation, distant || misses % 4 == 2)
        }
        guard let request else { return pose }
        lastRequest = now
        worker.async { [self] in
            let sample = autoreleasepool {
                let source = request.full ? input : (downsample(input) ?? input)
                return Sample(tracker.detect(source), time: now)
            }
            lock.withLock {
                busy = false
                guard request.id == generation else { return }
                if let sample {
                    result = sample
                    misses = 0
                } else {
                    misses += 1
                }
            }
        }
        return pose
    }

    private func interpolate(_ latest: Sample?, now: Double) -> [String:Double]? {
        guard let latest, now - latest.time <= 0.32 else {
            clearPose()
            return nil
        }
        let p = latest.pose
        if let old = previous, latest.time > old.time {
            let dt = latest.time - old.time
            let delta = p - old.pose
            let distance = hypot(delta.x, delta.y * 0.5625)
            if dt > 0.015, dt < 0.16, distance < p.z * 0.6, abs(delta.w) < 0.55 {
                let moving = distance > 0.005 || abs(delta.w) > 0.03
                if moving { lastMotion = now }
                speed = moving ? delta / dt : .zero
            } else {
                // A new face or a discontinuity should never animate across the image.
                speed = .zero
                drawn = nil
            }
        }
        previous = latest

        // Compensate for a short inference delay, but stop predicting on a missed face.
        // Keep size independent from velocity to avoid pulsing with landmark noise.
        let lead = min(0.065, max(0, now - latest.time)) * 0.9
        let limit = p.z * 0.18
        func offset(_ rate: Double, _ bound: Double) -> Double {
            min(bound, max(-bound, rate * lead))
        }
        let target = p + SIMD4(offset(speed.x, limit), offset(speed.y, limit * 1.78),
                               0, offset(speed.w, 0.22))
        var next = target
        if let prior = drawn {
            let dt = max(0, now - lastDraw)
            let tau = now - lastMotion < 0.12 ? 0.014 : 0.045
            next = prior + (target - prior) * (1 - exp(-dt / tau))
            next.z = prior.z + (p.z - prior.z) * (1 - exp(-dt / 0.065))
        }
        lastDraw = now
        drawn = next
        return ["x": next.x, "y": next.y, "width": next.z, "angle": next.w]
    }

    /// Scale only the detector input. BGRA channel order is preserved by vImage.
    private func downsample(_ input: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(input), h = CVPixelBufferGetHeight(input)
        guard w > 640, CVPixelBufferGetPixelFormatType(input) == kCVPixelFormatType_32BGRA else { return nil }
        let height = max(1, (640 * h + w / 2) / w)
        if reduced.map(CVPixelBufferGetHeight) != height {
            let attrs: [String:Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                                       kCVPixelBufferMetalCompatibilityKey as String: true]
            guard CVPixelBufferCreate(nil, 640, height, kCVPixelFormatType_32BGRA,
                                      attrs as CFDictionary, &reduced) == kCVReturnSuccess else { return nil }
        }
        guard let reduced, CVPixelBufferLockBaseAddress(input, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(input, .readOnly) }
        guard CVPixelBufferLockBaseAddress(reduced, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(reduced, []) }
        guard let src = CVPixelBufferGetBaseAddress(input),
              let dst = CVPixelBufferGetBaseAddress(reduced) else { return nil }
        var a = vImage_Buffer(data: src, height: UInt(h), width: UInt(w), rowBytes: CVPixelBufferGetBytesPerRow(input))
        var b = vImage_Buffer(data: dst, height: UInt(height), width: 640, rowBytes: CVPixelBufferGetBytesPerRow(reduced))
        guard vImageScale_ARGB8888(&a, &b, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return reduced
    }
}
