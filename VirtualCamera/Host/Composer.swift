import Foundation
import CoreImage
import CoreVideo
import CoreMedia

enum FeedError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(s) = self { return s }; return nil }
}

/// Local camera composition. Core Image coordinates start at the lower left.
/// Each 1500 × 1440 texture anchors the 1000 px brim at (750,500) in Core Image.
final class Composer {
    private let tracking = FaceTracking()
    private let context = CIContext(options:[.cacheIntermediates:false])
    private let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    private let frame = CGRect(x:0,y:0,width:1280,height:720)
    private let artwork: [HatStyle:CIImage]
    var style = HatStyle.classic
    private let pool: CVPixelBufferPool
    private(set) var currentPose: [String:Double]?
    var trackedAt: Double? { tracking.trackedAt }
    var effect = true {
        didSet {
            if oldValue && !effect {
                tracking.reset()
                currentPose = nil
            }
        }
    }
    var snow = false
    var size = 1.0
    var height = 0.0
    var seesFace: Bool { currentPose != nil }

    init(directory: URL) throws {
        var images = [HatStyle:CIImage]()
        for hat in HatStyle.allCases {
            let url = directory.appendingPathComponent("Hat-\(hat.rawValue).png")
            guard let image = CIImage(contentsOf:url) else {
                throw FeedError.message("Не удалось загрузить шапку «\(hat.title)».")
            }
            images[hat] = image
        }
        artwork = images
        let attrs: [String:Any] = [
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:1280,kCVPixelBufferHeightKey as String:720,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:],
            kCVPixelBufferMetalCompatibilityKey as String:true
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil,nil,attrs as CFDictionary,&pool) == kCVReturnSuccess, let pool
            else {throw FeedError.message("Не удалось выделить память для кадров.")}
        self.pool = pool
    }

    func compose(_ input: CVPixelBuffer, now: Double) throws -> CVPixelBuffer {
        currentPose = effect ? tracking.update(input, now: now) : nil
        let ci = CIImage(cvPixelBuffer:input)
        let w = ci.extent.width, h = ci.extent.height
        let scale = max(frame.width / w, frame.height / h)
        let shiftX = (frame.width-w*scale)/2, shiftY = (frame.height-h*scale)/2
        var output = ci.transformed(by:CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:shiftX,ty:shiftY)).cropped(to:frame)
        if let art=artwork[style], let p=currentPose, let width=p["width"], let angle=p["angle"], let cx=p["x"], let cy=p["y"] {
            let span = width*w*scale
            let x = shiftX + cx*w*scale + sin(angle)*span*height
            let y = shiftY + (1-cy)*h*scale + cos(angle)*span*height
            let s = span * size / 1000
            let transform = CGAffineTransform(translationX:x,y:y).rotated(by:-angle).scaledBy(x:s,y:s)
                .translatedBy(x:-750,y:-500)
            output = art.transformed(by:transform).composited(over:output).cropped(to:frame)
        }
        var pixel: CVPixelBuffer?
        let limits = [kCVPixelBufferPoolAllocationThresholdKey as String:12] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,limits,&pixel) == kCVReturnSuccess,
              let pixel else { throw FeedError.message("Очередь видеокадров заполнена. Перезапусти передачу.") }
        context.render(output,to:pixel,bounds:frame,colorSpace:rgb)
        if snow { try Snowfall.draw(on:pixel,now:now) }
        return pixel
    }
}
