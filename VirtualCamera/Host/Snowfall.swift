import SwiftUI
import CoreVideo

/// Coordinates start at the top left. Time in seconds keeps motion independent
/// of the frame rate in both the preview and the outgoing video.
enum Snowfall {
    private struct Flake {
        let x, y, depth, phase, frequency, radius, opacity: Double
        let kind: Int
    }

    private static let flakes: [Flake] = {
        var seed: UInt32 = 197812
        func next() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 4294967296
        }
        return (0..<168).map { i in
            let x = next(), y = next(), d = next()
            let kind = i % 16 == 0 ? 2 : d > 0.88 ? 1 : 0
            let radius = kind == 2 ? 8 + d*5 : kind == 1 ? 7 + d*4 : 1.6 + d*d*5
            let opacity = kind == 2 ? 0.84 : kind == 1 ? 0.60 : 0.62 + d*0.36
            return Flake(x:x,y:y,depth:d,phase:next()*2*Double.pi,frequency:0.65+next()*0.8,
                         radius:radius,opacity:opacity,kind:kind)
        }
    }()

    private static let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    private static let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    // Three reusable sprites: a small flake, a defocused flake and an ice crystal.
    private static let sprites: [CGImage] = (0..<3).map { kind in
        let c = CGContext(data:nil,width:64,height:64,bitsPerComponent:8,bytesPerRow:256,
                          space:rgb,bitmapInfo:bitmap)!
        c.translateBy(x:32,y:32)
        let positions: [CGFloat] = [0, kind == 0 ? 0.43 : 0.16, 0.75, 1]
        let alphas: [CGFloat] = kind == 2 ? [0.85,0.42,0.07,0] : [1,0.95,kind == 0 ? 0.47 : 0.21,0]
        let colors = alphas.map { CGColor(red:0.92,green:0.98,blue:1,alpha:$0) }
        let glow = CGGradient(colorsSpace:rgb,colors:colors as CFArray,locations:positions)!
        c.drawRadialGradient(glow,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:32,options:[])
        if kind == 2 {
            c.setStrokeColor(CGColor(gray:1,alpha:1))
            c.setLineCap(.round)
            c.setLineWidth(4.5)
            for _ in 0..<6 {
                c.move(to:.zero)
                c.addLine(to:CGPoint(x:0,y:28))
                c.move(to:CGPoint(x:-7,y:21))
                c.addLine(to:CGPoint(x:0,y:14))
                c.addLine(to:CGPoint(x:7,y:21))
                c.strokePath()
                c.rotate(by:.pi/3)
            }
        }
        return c.makeImage()!
    }

    // Draw straight into the outgoing BGRA frame, before the driver and the
    // mirrored preview receive it. No full-size transparent image per frame.
    static func draw(on pixel:CVPixelBuffer, now:Double) throws {
        let error = FeedError.message("Не удалось наложить снег на видео.")
        guard CVPixelBufferLockBaseAddress(pixel,[]) == kCVReturnSuccess else { throw error }
        defer { CVPixelBufferUnlockBaseAddress(pixel,[]) }
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        guard let address=CVPixelBufferGetBaseAddress(pixel),
              let c=CGContext(data:address,width:w,height:h,bitsPerComponent:8,
                              bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),space:rgb,bitmapInfo:bitmap)
        else { throw error }
        c.translateBy(x:0,y:CGFloat(h))
        c.scaleBy(x:1,y:-1)
        paint(c,size:CGSize(width:w,height:h),now:now)
    }

    static func paint(_ c:CGContext,size:CGSize,now t:Double) {
        let scale = min(size.width/1000,size.height/720)
        guard scale > 0 else { return }
        let width = size.width/scale, height = size.height/scale
        let gust = 18*sin(t*0.49) + 10*sin(t*0.23)
        c.saveGState()
        c.scaleBy(x:scale,y:scale)
        c.interpolationQuality = .low
        for flake in flakes {
            let d=flake.depth, phase=flake.phase+t*flake.frequency
            let drift = (0.4+d)*(gust+12*sin(phase)) + (4+d*6)*t
            let x = ((width+32)*(flake.x+1)+drift).truncatingRemainder(dividingBy:width+32) - 16
            let y = ((height+32)*flake.y+(46+124*d)*t).truncatingRemainder(dividingBy:height+32) - 16
            // Thin the foreground in the centre without requiring face detection.
            let dx=(x/width-0.5)*3.9, dy=(y/height-0.46)*2.65
            let fade = 0.29+0.71*min(1,dx*dx+dy*dy)
            c.setAlpha(flake.opacity*fade*(0.90+0.10*sin(phase*1.6)))
            let r=flake.radius
            if flake.kind == 2 {
                c.saveGState()
                c.translateBy(x:x,y:y)
                c.rotate(by:phase*0.33)
                c.draw(sprites[2],in:CGRect(x:-r,y:-r,width:r*2,height:r*2))
                c.restoreGState()
            } else {
                c.draw(sprites[flake.kind],in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
            }
        }
        c.restoreGState()
    }
}

/// The camera stays off when trying the effect on the welcome screen.
struct SnowPreview: View {
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/24)) { timeline in
            Canvas { graphics,size in
                graphics.withCGContext { c in
                    Snowfall.paint(c,size:size,now:timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
