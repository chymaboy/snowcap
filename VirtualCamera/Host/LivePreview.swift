import AVFoundation
import SwiftUI

/// Main thread only. The preview shares the outgoing IOSurface and has its own
/// timing. It must not change the sample sent to the virtual camera.
final class PreviewFrames {
    weak var display: AVSampleBufferDisplayLayer?
    private var format: CMVideoFormatDescription?

    @discardableResult
    func present(_ frame: CVPixelBuffer) -> Bool {
        guard let renderer = display?.sampleBufferRenderer else { return false }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
        }
        guard renderer.isReadyForMoreMediaData else { return false }
        if format.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer:frame) }) != true {
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil, imageBuffer:frame,
                                                               formatDescriptionOut:&format) == noErr else { return false }
        }
        guard let format else { return false }
        var timing = CMSampleTimingInfo(duration:CMTime(value:1, timescale:30),
                                        presentationTimeStamp:CMClock.hostTimeClock.time,
                                        decodeTimeStamp:.invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator:nil, imageBuffer:frame, formatDescription:format,
                                                      sampleTiming:&timing, sampleBufferOut:&sample) == noErr,
              let sample else { return false }
        renderer.enqueue(sample)
        return true
    }

    func clear() {
        display?.sampleBufferRenderer.flush(removingDisplayedImage:true, completionHandler:nil)
        format = nil
    }
}

struct LivePreview: NSViewRepresentable {
    let frames: PreviewFrames
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let display = AVSampleBufferDisplayLayer()
        display.videoGravity = .resizeAspect
        display.frame = view.bounds
        display.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        display.setAffineTransform(CGAffineTransform(scaleX:-1, y:1))
        view.layer?.addSublayer(display)
        frames.display = display
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
