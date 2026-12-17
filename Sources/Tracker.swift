import Foundation
import CoreVideo
import Vision

/// Reuse on one serial queue. Only the brim pose leaves the detector.
final class Tracker {
    private let request = VNDetectFaceLandmarksRequest()

    func detect(_ pixel: CVPixelBuffer) -> [String: Double]? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .up)
        guard (try? handler.perform([request])) != nil,
              let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })
        else { return nil }
        return pose(of: face, in: CGSize(width: CVPixelBufferGetWidth(pixel), height: CVPixelBufferGetHeight(pixel)))
    }

    private func pose(of face: VNFaceObservation, in size: CGSize) -> [String: Double]? {
        // Work in unmirrored image pixels, with y increasing downwards. Computing
        // angles in normalized coordinates would distort tilt on widescreen video.
        let box = face.boundingBox
        let faceWidth = box.width * size.width
        guard faceWidth >= 22 else { return nil }
        var anchor = CGPoint(x: box.midX * size.width, y: (1 - box.midY) * size.height)
        var angle = -(face.roll?.doubleValue ?? 0)
        var span = faceWidth
        var lift = 0.39 * box.height * size.height
        var offset: CGFloat = 0

        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            guard let region, region.pointCount > 0 else { return [] }
            return region.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) }
        }
        func center(_ points: [CGPoint]) -> CGPoint? {
            guard !points.isEmpty else { return nil }
            let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
            return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
        }

        if let landmarks = face.landmarks,
           let a = center(points(landmarks.leftEye)), let b = center(points(landmarks.rightEye)),
           hypot(b.x - a.x, b.y - a.y) > 0.18 * faceWidth {
            let (left, right) = a.x <= b.x ? (a, b) : (b, a)
            angle = atan2(right.y - left.y, right.x - left.x)
            anchor = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)

            // The jaw outline stays closer to the center of the skull than the
            // eye midpoint during a turn. Project it onto the tilted eye line.
            let c = cos(angle), s = sin(angle)
            let contour = points(landmarks.faceContour).map { ($0.x - anchor.x) * c + ($0.y - anchor.y) * s }
            if let lo = contour.min(), let hi = contour.max(), hi - lo > 0.65 * faceWidth {
                span = min(hi - lo, faceWidth * 1.2)
                offset = (hi + lo) / 2
            }
            let brows = points(landmarks.leftEyebrow) + points(landmarks.rightEyebrow)
            let browHeight = brows.map { ($0.x - anchor.x) * s - ($0.y - anchor.y) * c }.max() ?? 0
            lift = max(0.25 * span, min(0.35 * span, browHeight + 0.105 * span))
        }

        let x = anchor.x + offset * cos(angle) + lift * sin(angle)
        let y = anchor.y + offset * sin(angle) - lift * cos(angle)
        guard x.isFinite, y.isFinite, span.isFinite, angle.isFinite else { return nil }
        return ["x": x / size.width, "y": y / size.height,
                "width": 1.24 * span / size.width, "angle": angle]
    }
}
