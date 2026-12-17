import Foundation
import CoreMedia
import CoreMediaIO
import CoreVideo
import CoreImage

/// --loopback only reads back from our virtual device, without saving frames.
@main
struct Probe {
    static let expectedName = CameraSink.Target.virtualCamera4Mac.cameraName
    static let expectedUID = "B9E1C0F2-6A2E-4B7D-9C3A-2F1E7D4A5C6B"

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.isEmpty || args == ["--send"] || args == ["--loopback"] else {
            print("Usage: snowcap-probe [--send | --loopback]")
            exit(64)
        }
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        let screens = read(system, kCMIOHardwarePropertyAllowScreenCaptureDevices, UInt32(0))
        let wireless = read(system, kCMIOHardwarePropertyAllowWirelessScreenCaptureDevices, UInt32(0))
        print("CMIO allowScreen=\(screens.map(String.init) ?? "?") allowWireless=\(wireless.map(String.init) ?? "?")")

        do {
            var found = false
            var exact = false
            var paired = false
            for device in try objects(system, kCMIOHardwarePropertyDevices) {
                let uid = string(device, kCMIODevicePropertyDeviceUID)
                let name = string(device, kCMIOObjectPropertyName)
                let uidMatch = uid?.uppercased() == expectedUID
                let nameMatch = name == expectedName
                guard uidMatch || nameMatch else { continue }
                found = true
                print("device=\(device) name=\(name ?? "?") uid=\(uid ?? "?") nameMatch=\(nameMatch) uidMatch=\(uidMatch)")
                let streams = try objects(device, kCMIODevicePropertyStreams)
                print("streams=\(streams)")
                for (index, id) in streams.enumerated() { describe(id, at: index) }
                if uidMatch && nameMatch {
                    exact = true
                    paired = streams.count == 2
                    let running = read(device,kCMIODevicePropertyDeviceIsRunningSomewhere,UInt32(0))
                    print("running=\(running.map(String.init) ?? "unknown")")
                    if !args.isEmpty && running != 0 { throw Failure("Not verified idle, skipping test.") }
                    if paired && args == ["--loopback"] {try loopback(device, streams[0])}
                }
            }
            guard found else { print("VirtualCamera4Mac not visible in CMIO"); exit(1) }
            guard exact else { print("VirtualCamera4Mac identity mismatch"); exit(2) }
            guard paired else { print("Expected a source and a sink"); exit(3) }
            if args == ["--send"] { try sendTestFrames() }
        } catch {
            print(error.localizedDescription)
            exit(4)
        }
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: UInt32(selector),
                                  mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
                                  mElement: UInt32(kCMIOObjectPropertyElementMain))
    }

    private static func read<T>(_ object: CMIOObjectID, _ selector: Int, _ empty: T) -> T? {
        var property = address(selector)
        var value = empty
        var used: UInt32 = 0
        let status = withUnsafeMutableBytes(of: &value) { bytes in
            CMIOObjectGetPropertyData(object, &property, 0, nil, UInt32(bytes.count), &used, bytes.baseAddress!)
        }
        guard status == noErr, used == MemoryLayout<T>.size else { return nil }
        return value
    }

    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        let ref = read(object, selector, Optional<Unmanaged<CFString>>.none) ?? nil
        guard let ref else { return nil }
        return ref.takeRetainedValue() as String
    }

    private static func objects(_ object: CMIOObjectID, _ selector: Int) throws -> [CMIOObjectID] {
        var property = address(selector)
        var size: UInt32 = 0
        try check(CMIOObjectGetPropertyDataSize(object, &property, 0, nil, &size), "CMIO list size")
        guard size != 0 else { return [] }
        let stride = UInt32(MemoryLayout<CMIOObjectID>.stride)
        guard size % stride == 0 else { throw Failure("Invalid CMIO object list size") }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size / stride))
        var used: UInt32 = 0
        let status = ids.withUnsafeMutableBytes { bytes in
            CMIOObjectGetPropertyData(object, &property, 0, nil, size, &used, bytes.baseAddress!)
        }
        try check(status, "CMIO list read")
        guard used <= size, used % stride == 0 else { throw Failure("Incomplete CMIO object list") }
        return Array(ids.prefix(Int(used / stride)))
    }

    private static func describe(_ stream: CMIOStreamID, at index: Int) {
        let direction = read(stream, kCMIOStreamPropertyDirection, UInt32(0))
        let fps = read(stream, kCMIOStreamPropertyFrameRate, 0.0)
        let active = read(stream, kCMIOStreamPropertyFormatDescription,
                          Optional<Unmanaged<CMFormatDescription>>.none) ?? nil
        let catalog = read(stream, kCMIOStreamPropertyFormatDescriptions,
                           Optional<Unmanaged<CFArray>>.none) ?? nil
        let current = active.map { label($0.takeRetainedValue()) } ?? "?"
        let formats = (catalog?.takeRetainedValue() as? [CMFormatDescription])?.map(label) ?? [current]
        print("stream[\(index)]=\(stream) direction=\(direction.map(String.init) ?? "?") " +
              "fps=\(fps.map { String($0) } ?? "?") active=\(current) formats=\(formats)")
    }

    private static func label(_ format: CMFormatDescription) -> String {
        let dim = CMVideoFormatDescriptionGetDimensions(format)
        var subtype = CMFormatDescriptionGetMediaSubType(format).bigEndian
        let code = withUnsafeBytes(of: &subtype) { String(decoding: $0, as: UTF8.self) }
        return "\(dim.width)x\(dim.height) \(code)"
    }

    private static func loopback(_ device:CMIODeviceID,_ source:CMIOStreamID) throws {
        let path = "Art/Hat-classic.png"
        guard let art = CIImage(contentsOf:URL(fileURLWithPath:path)),
              art.extent.size == CGSize(width:1500,height:1440)
        else { throw Failure("Expected a 1500x1440 texture at " + path) }
        let context=CIContext()
        let bg=CIImage(color:CIColor(red:0.11,green:0.34,blue:0.35)).cropped(to:CGRect(x:0,y:0,width:1280,height:720))
        // Keep the brim at (640,170) so the centre sample falls on the red crown.
        let position = CGAffineTransform(translationX:640,y:170)
            .scaledBy(x:0.5,y:0.5).translatedBy(x:-750,y:-500)
        let hat=art.transformed(by:position)
        let pixel=try solid(0xff105854)
        context.render(hat.composited(over:bg).cropped(to:bg.extent),to:pixel)
        var q:Unmanaged<CMSimpleQueue>?
        try check(CMIOStreamCopyBufferQueue(source, {_,_,_ in}, nil,&q),"Read virtual device")
        guard let queue=q?.takeRetainedValue() else {throw Failure("No output queue")}
        try check(CMIODeviceStartStream(device,source),"Start virtual device")
        defer {CMIODeviceStopStream(device,source)}
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let sink=try CameraSink(target:.virtualCamera4Mac)
        defer {sink.close()}
        var sent=0,received=0,matches=0
        let rgb=CGColorSpace(name:CGColorSpace.sRGB)!
        func isHat(_ buffer:CVPixelBuffer) -> Bool {
            let frame=CIImage(cvPixelBuffer:buffer)
            var bytes=[UInt8](repeating:0,count:4)
            func sample(_ x:Int,_ y:Int)->[UInt8] {
                context.render(frame,toBitmap:&bytes,rowBytes:4,bounds:CGRect(x:x,y:y,width:1,height:1),format:.RGBA8,colorSpace:rgb)
                return bytes
            }
            let center=sample(640,350),top=sample(40,40)
            return center[0]>140 && center[1]<95 && center[2]<100 && top[0]<75 && top[1]>50 && top[2]>50
        }
        for _ in 0..<45 {
            if try sink.send(pixel){sent+=1}
            RunLoop.current.run(until: Date().addingTimeInterval(1.0/30))
            while let element=CMSimpleQueueDequeue(queue) {
                let sample=Unmanaged<CMSampleBuffer>.fromOpaque(element).takeRetainedValue()
                if let image=CMSampleBufferGetImageBuffer(sample) {
                    received+=1
                    if isHat(image){matches+=1}
                }
            }
        }
        print("VirtualCamera4Mac loopback: sent=\(sent), received=\(received), hat=\(matches)")
        if matches<3 {throw Failure("No recognizable frames received")}
    }

    private static func sendTestFrames() throws {
        // Immutable IOSurfaces so the producer never overwrites an in-flight frame.
        let colors: [UInt32] = [0xffdb3545, 0xff2eaa76, 0xff478ef5]
        let frames = try colors.map(solid)
        let sink = try CameraSink(target: .virtualCamera4Mac)
        defer { sink.close() }
        var accepted = 0
        for n in 0..<45 {
            if try sink.send(frames[n / 15]) { accepted += 1 }
            Thread.sleep(forTimeInterval: 1.0 / 30)
        }
        print("synthetic 1280x720 BGRA enqueued=\(accepted) dropped=\(45 - accepted)")
        guard accepted > 1 else { throw Failure("Sink did not drain its queue") }
    }

    private static func solid(_ bgra: UInt32) throws -> CVPixelBuffer {
        let properties = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        var pixel: CVPixelBuffer?
        try check(CVPixelBufferCreate(kCFAllocatorDefault, 1280, 720, kCVPixelFormatType_32BGRA,
                                      properties, &pixel), "Create IOSurface")
        guard let pixel else { throw Failure("No pixel buffer") }
        try check(CVPixelBufferLockBaseAddress(pixel, []), "Lock IOSurface")
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { throw Failure("No pixel data") }
        let rowBytes = CVPixelBufferGetBytesPerRow(pixel)
        for row in 0..<720 {
            base.advanced(by: row * rowBytes).initializeMemory(as: UInt32.self, repeating: bgra, count: 1280)
        }
        return pixel
    }

    private static func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else { throw Failure("\(operation) failed (\(status))") }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}
