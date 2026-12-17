import Foundation
import CoreMedia
import CoreMediaIO
import CoreVideo

/// Use one serial queue for the lifetime of this producer.
public final class CameraSink {
    public enum Target: String {
        case virtualCamera4Mac

        public var cameraName: String {
            switch self {
            case .virtualCamera4Mac: return "VirtualCamera4Mac"
            }
        }

        fileprivate var uid: String {
            switch self {
            // VirtualCamera4Mac v0.0.7, Sources/VirtualCameraCore/VirtualCameraIdentity.swift.
            case .virtualCamera4Mac: return "B9E1C0F2-6A2E-4B7D-9C3A-2F1E7D4A5C6B"
            }
        }
    }

    private let device: CMIODeviceID
    private let stream: CMIOStreamID
    private var queue: CMSimpleQueue?
    private var format: CMVideoFormatDescription?

    private static func find(_ target: Target) throws -> CMIODeviceID? {
        let devices = try objects(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
        return devices.first {
            string($0, kCMIODevicePropertyDeviceUID)?.uppercased() == target.uid &&
            string($0, kCMIOObjectPropertyName) == target.cameraName
        }
    }

    static var driverVisible: Bool { (try? find(.virtualCamera4Mac)) != nil }

    public init(target: Target = .virtualCamera4Mac) throws {
        guard let camera = try Self.find(target) else {
            throw Failure("Камера «\(target.cameraName)» не найдена. Проверьте, включено ли расширение камеры в настройках macOS.")
        }
        let streams = try Self.objects(camera, kCMIODevicePropertyStreams)
        guard streams.count == 2 else {
            throw Failure("У камеры «\(target.cameraName)» нет ожидаемой пары видеопотоков.")
        }
        device = camera
        stream = streams[1] // The extension registers its source first, then its sink.
        var copied: Unmanaged<CMSimpleQueue>?
        // Poll occupancy on the frame queue. The callback never retains the producer.
        let status = CMIOStreamCopyBufferQueue(stream, { _, _, _ in }, nil, &copied)
        let bufferQueue = copied?.takeRetainedValue()
        try Self.check(status, "Не удалось получить очередь камеры")
        guard let bufferQueue else { throw Failure("Очередь камеры недоступна.") }
        try Self.check(CMIODeviceStartStream(device, stream), "Не удалось открыть вход камеры")
        queue = bufferQueue
    }

    /// Returns false under backpressure. Never block capture or queue stale frames.
    public func send(_ pixel: CVPixelBuffer) throws -> Bool {
        guard let queue else { throw Failure("Вход камеры закрыт.") }
        guard CVPixelBufferGetWidth(pixel) == 1280, CVPixelBufferGetHeight(pixel) == 720,
              CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetIOSurface(pixel) != nil else {
            throw Failure("Требуется кадр BGRA 1280 × 720 с IOSurface.")
        }
        guard CMSimpleQueueGetCount(queue) == 0 else { return false }

        if format.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: pixel) }) != true {
            var description: CMVideoFormatDescription?
            try Self.check(CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescriptionOut: &description
            ), "Не удалось получить формат кадра")
            format = description
        }
        guard let format else { throw Failure("Формат кадра недоступен.") }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClock.hostTimeClock.time,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        try Self.check(CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample
        ), "Не удалось упаковать кадр")
        guard let sample else { throw Failure("Кадр недоступен.") }

        // CMSimpleQueue holds raw pointers. The CMIO sink takes ownership on success.
        let retained = Unmanaged.passRetained(sample)
        let status = CMSimpleQueueEnqueue(queue, element: retained.toOpaque())
        if status != noErr {
            retained.release()
            if status == kCMSimpleQueueError_QueueIsFull { return false }
            throw Failure("Не удалось передать кадр в камеру", status)
        }
        return true
    }

    public func close() {
        guard queue != nil else { return }
        CMIODeviceStopStream(device, stream)
        queue = nil
        format = nil
    }

    deinit { close() }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout.size(ofValue: value))
        let status = CMIOObjectGetPropertyData(object, &property, 0, nil, size, &used, &value)
        guard status == noErr, used == size, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func objects(_ object: CMIOObjectID, _ selector: Int) throws -> [CMIOObjectID] {
        var property = address(selector)
        var size: UInt32 = 0
        try check(CMIOObjectGetPropertyDataSize(object, &property, 0, nil, &size),
                  "Не удалось определить размер списка устройств или потоков")
        guard size > 0 else { return [] }
        let stride = UInt32(MemoryLayout<CMIOObjectID>.stride)
        guard size % stride == 0 else { throw Failure("Неверный размер списка Core Media I/O.") }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size / stride))
        var used: UInt32 = 0
        let status = ids.withUnsafeMutableBytes { bytes in
            CMIOObjectGetPropertyData(object, &property, 0, nil, size, &used, bytes.baseAddress!)
        }
        try check(status, "Не удалось получить список устройств или потоков")
        guard used <= size, used % stride == 0 else { throw Failure("Некорректный список Core Media I/O.") }
        return Array(ids.prefix(Int(used / stride)))
    }

    private static func check(_ status: OSStatus, _ message: String) throws {
        if status != noErr { throw Failure(message, status) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String, _ status: OSStatus? = nil) {
            errorDescription = status.map { "\(message) (OSStatus \($0))." } ?? message
        }
    }
}
