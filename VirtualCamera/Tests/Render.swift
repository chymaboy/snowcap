import Foundation
import CoreImage
import CoreVideo

@main
struct RenderTest {
    static func main() throws {
        guard CommandLine.arguments.count==2,
              let source = CIImage(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])) else {
            throw FeedError.message("Передайте путь к файлу astronaut.png.")
        }
        let context=CIContext()
        let matte=CIImage(color:CIColor(red:0.1,green:0.2,blue:0.2)).cropped(to:CGRect(x:0,y:0,width:1280,height:720))
        let compositing=try Composer(directory:URL(fileURLWithPath:"Art"))
        var input:CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String:[:]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,attrs,&input)==0)
        let sample=input!
        func changeSource(_ dx:Double) {
            let frame=source.transformed(by:CGAffineTransform(translationX:384+dx,y:60)).composited(over:matte)
            context.render(frame,to:sample)
        }
        func red(_ image:CVPixelBuffer)->(Int,Double) {
            precondition(CVPixelBufferGetIOSurface(image) != nil)
            precondition(CVPixelBufferGetPixelFormatType(image)==kCVPixelFormatType_32BGRA)
            precondition(CVPixelBufferGetWidth(image)==1280 && CVPixelBufferGetHeight(image)==720)
            CVPixelBufferLockBaseAddress(image,.readOnly)
            defer {CVPixelBufferUnlockBaseAddress(image,.readOnly)}
            var n=0,xsum=0
            let bytes=CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to:UInt8.self)
            for y in 0..<211 {
                let row=bytes.advanced(by:y*CVPixelBufferGetBytesPerRow(image))
                for x in 0..<1280 where row[4*x+2]>140 && row[4*x+1]<90 && row[4*x]<110 {n+=1; xsum+=x}
            }
            return (n,Double(xsum)/Double(max(n,1)))
        }
        // Hold the input stable until the asynchronous measurement has been consumed.
        func trackedFrame(at time:Double) throws -> CVPixelBuffer {
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            repeat {
                let frame = try compositing.compose(sample,now:time)
                if compositing.trackedAt == time && compositing.seesFace { return frame }
                Thread.sleep(forTimeInterval:0.005)
            } while ProcessInfo.processInfo.systemUptime < deadline
            throw FeedError.message("Не получено положение шапки для кадра \(time).")
        }
        changeSource(0)
        let normal=red(sample)
        let left=try red(trackedFrame(at:1))
        precondition(compositing.seesFace && left.0 > normal.0 + 500)
        changeSource(120)
        let right=try red(trackedFrame(at:2))
        precondition(compositing.seesFace && right.1-left.1>75)
        // Compare all six overlays on the same tracked pose, without restarting capture.
        func forehead(_ image:CVPixelBuffer) -> [UInt8] {
            CVPixelBufferLockBaseAddress(image,.readOnly)
            defer {CVPixelBufferUnlockBaseAddress(image,.readOnly)}
            var bytes=[UInt8]()
            let base=CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to:UInt8.self)
            for y in stride(from:0,to:260,by:2) {
                let row=base.advanced(by:y*CVPixelBufferGetBytesPerRow(image))
                for x in stride(from:580,to:880,by:2) {
                    for channel in 0..<3 {bytes.append(row[4*x+channel])}
                }
            }
            return bytes
        }
        var samples=[forehead(sample)]
        var grid=CIImage.empty()
        for (index,style) in HatStyle.allCases.enumerated() {
            compositing.style=style
            let overlay=try compositing.compose(sample,now:2)
            precondition(compositing.seesFace)
            let pixels=forehead(overlay)
            for other in samples {
                let difference=zip(pixels,other).filter {abs(Int($0)-Int($1)) > 40}.count
                precondition(difference>300,"Missing or duplicate overlay \(style.title)")
            }
            samples.append(pixels)
            let crop=CIImage(cvPixelBuffer:overlay).cropped(to:CGRect(x:566,y:410,width:310,height:310))
            let position=CGAffineTransform(translationX:CGFloat(310*(index%3)-566),y:CGFloat(310*(1-index/3)-410))
            grid=crop.transformed(by:position).composited(over:grid)
        }
        if let filename=ProcessInfo.processInfo.environment["SNOWCAP_SAMPLE"] {
            try context.writePNGRepresentation(of:grid,to:URL(fileURLWithPath:filename),format:.RGBA8,
                                               colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!)
        }
        print("PASS \(samples.count-1) distinct live styles")
        compositing.effect=false
        let off=try red(compositing.compose(sample,now:3))
        precondition(!compositing.seesFace && off.0 < left.0 / 4)
        print("PASS 1280x720 BGRA IOSurface. Hat pixels \(left.0), shifted \(Int(right.1-left.1)) px, off \(off.0).")

        // The portrait occupies the middle of the frame. Compare the two
        // outer strips against the flat background, independently of the hat.
        // Summing brightness across each strip tolerates sideways drift.
        func snowProfile(_ image: CVPixelBuffer) -> [Int] {
            CVPixelBufferLockBaseAddress(image,.readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image,.readOnly) }
            let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to:UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(image)
            var profile = [Int](repeating:0, count:720 * 2)
            for y in 0..<720 {
                let row = base.advanced(by:y * stride)
                for x in 0..<320 {
                    profile[y] += max(0, Int(row[4*x+2]) - 110)
                    profile[720+y] += max(0, Int(row[4*(960+x)+2]) - 110)
                }
            }
            return profile
        }

        changeSource(0)
        compositing.style = .classic
        let combinations = [(false,false), (false,true), (true,true), (true,false)]
        for (index, pair) in combinations.enumerated() {
            let (hat, snow) = pair
            compositing.effect = hat
            compositing.snow = snow
            let now = 4 + Double(index)/5
            let frame = try hat ? trackedFrame(at:now) : compositing.compose(sample, now:now)
            let hatPixels = red(frame).0
            precondition(compositing.seesFace == hat && (hatPixels > normal.0 + 500) == hat,
                         "Hat state is incorrect when hat=\(hat), snow=\(snow)")
            let brightness = snowProfile(frame).reduce(0,+)
            precondition(snow ? brightness > 500 : brightness == 0,
                         "Snow state is incorrect when hat=\(hat), snow=\(snow)")
            if hat && snow, let filename = ProcessInfo.processInfo.environment["SNOWCAP_SAMPLE"] {
                let base = URL(fileURLWithPath:filename).deletingPathExtension()
                let url = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + "-snow.png")
                try context.writePNGRepresentation(of:CIImage(cvPixelBuffer:frame), to:url, format:.RGBA8,
                                                   colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!)
            }
        }

        // Disable and re-enable with a measurement in flight. Never revive the old pose.
        _ = try compositing.compose(sample,now:4.7)
        compositing.effect = false
        precondition(compositing.trackedAt == nil && !compositing.seesFace)
        compositing.effect = true
        _ = try compositing.compose(sample,now:4.71)
        precondition(!compositing.seesFace)
        _ = try trackedFrame(at:4.71)
        print("PASS fresh detection after toggling the hat.")

        // Keep tracking enabled but let the stale pose expire. Snow must
        // continue moving even though Vision can no longer find a face.
        context.render(matte,to:sample)
        compositing.snow = true
        let first = try snowProfile(compositing.compose(sample, now:5.5))
        let second = try snowProfile(compositing.compose(sample, now:5.5 + 1.0/30))
        precondition(!compositing.seesFace && first.reduce(0,+) > 500 && second.reduce(0,+) > 500)
        // BGRA row numbers increase downward. At 30 fps expect roughly 1–6 px.
        func correlation(_ dy:Int) -> Int {
            var sum = 0
            for start in [0,720] {
                for i in (start+8)..<(start+712) { sum += first[i] * second[i+dy] }
            }
            return sum
        }
        let down = (1...8).map { correlation($0) }.max()!
        let up = (1...8).map { correlation(-$0) }.max()!
        precondition(down > up, "Snow must move downward on the camera image")
        compositing.snow = false
        compositing.effect = false
        let clear = try compositing.compose(sample, now:5.6)
        precondition(snowProfile(clear).allSatisfy { $0 == 0 } && red(clear).0 == 0)
        print("PASS independent snow and hat controls, falling snow without a face, clean shutdown.")
    }
}
