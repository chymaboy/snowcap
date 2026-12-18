import CoreAudio
import Foundation

/// Read-only snapshot. Never change the system defaults or open an audio stream here.
struct MusicRoute: Equatable {
    struct Device: Equatable {
        let id: AudioDeviceID
        let name: String
        let rate: Double
    }

    let mic: Device
    let monitor: Device
    let cable: Device

    static func current() throws -> MusicRoute {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let devices = try ids(system, kAudioHardwarePropertyDevices)
        let cables = [("BlackHole2ch_UID", "BlackHole 2ch"), ("zoom.us.zoomaudiodevice.001", "ZoomAudioDevice")]
        let input = kAudioObjectPropertyScopeInput, output = kAudioObjectPropertyScopeOutput
        var failure = Failure("Для музыки нужен BlackHole 2ch или ZoomAudioDevice.")
        for (uid, name) in cables {
            guard let id = devices.first(where: { (try? string($0, kAudioDevicePropertyDeviceUID)) == uid }) else { continue }
            guard let cable = try? device(id, scopes: [input, output]), cable.name == name,
                  try read(id, kAudioDevicePropertyTransportType, UInt32(0)) == kAudioDeviceTransportTypeVirtual else {
                failure = Failure("Устройство \(name) недоступно. Проверь настройки звука.")
                continue
            }
            let mic = try read(system, kAudioHardwarePropertyDefaultInputDevice, AudioDeviceID(0))
            let monitor = try read(system, kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0))
            let alerts = try read(system, kAudioHardwarePropertyDefaultSystemOutputDevice, AudioDeviceID(0))
            guard try physical(mic), let source = try? device(mic, scopes: [input]) else {
                throw Failure("Выбери обычный микрофон в настройках звука macOS.")
            }
            guard try physical(monitor), let speakers = try? device(monitor, scopes: [output]) else {
                throw Failure("Выбери наушники или динамики для вывода звука в macOS.")
            }
            guard try excludesCable(alerts, uid: uid) else {
                throw Failure("Выбери наушники или динамики для звуковых эффектов macOS.")
            }
            return MusicRoute(mic: source, monitor: speakers, cable: cable)
        }
        throw failure
    }

    private static func physical(_ id: AudioDeviceID) throws -> Bool {
        guard id != 0 else { return false }
        switch try read(id, kAudioDevicePropertyTransportType, UInt32(0)) {
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypePCI,
             kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeFireWire,
             kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return true
        default: return false
        }
    }

    // macOS can send alerts to a separate multi-output device. Check even its offline members.
    private static func excludesCable(_ id: AudioDeviceID, uid: String, depth: Int = 0) throws -> Bool {
        guard id != 0, depth < 8, try string(id, kAudioDevicePropertyDeviceUID) != uid else { return false }
        var list = address(kAudioAggregateDevicePropertyFullSubDeviceList)
        let transport = try read(id, kAudioDevicePropertyTransportType, UInt32(0))
        if transport != kAudioDeviceTransportTypeAggregate && !AudioObjectHasProperty(id, &list) { return true }
        guard let raw = try read(id, list.mSelector, Unmanaged<CFArray>?.none),
              let members = raw.takeRetainedValue() as? [String], !members.isEmpty, !members.contains(uid) else { return false }
        return try ids(id, kAudioAggregateDevicePropertyActiveSubDeviceList).allSatisfy {
            try excludesCable($0, uid: uid, depth: depth + 1)
        }
    }

    private static func device(_ id: AudioDeviceID, scopes: [AudioObjectPropertyScope]) throws -> Device {
        let rate = try read(id, kAudioDevicePropertyNominalSampleRate, Double(0))
        guard rate.isFinite, rate > 0, try read(id, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1,
              try read(id, kAudioDevicePropertyIsHidden, UInt32(1)) == 0 else { throw Failure() }
        for scope in scopes {
            let streams = try ids(id, kAudioDevicePropertyStreams, scope)
            guard try streams.contains(where: {
                let format = try read($0, kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
                return format.mFormatID == kAudioFormatLinearPCM && format.mChannelsPerFrame > 0 && format.mSampleRate == rate
            }) else { throw Failure() }
        }
        return Device(id: id, name: try string(id, kAudioObjectPropertyName), rate: rate)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String = "Не удалось проверить аудиоустройства macOS.") { errorDescription = text }
    }

    private static func address(_ key: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
    }

    private static func read<T>(_ id: AudioObjectID, _ key: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var property = address(key), result = initial, size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &result) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0)
        }
        guard status == noErr, size == MemoryLayout<T>.size else { throw Failure() }
        return result
    }

    private static func string(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) throws -> String {
        guard let raw = try read(id, key, Unmanaged<CFString>?.none) else { throw Failure() }
        return raw.takeRetainedValue() as String
    }

    private static func ids(_ id: AudioObjectID, _ key: AudioObjectPropertySelector,
                            _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> [AudioObjectID] {
        var property = address(key, scope), size: UInt32 = 0
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr,
              size > 0, size % stride == 0 else { throw Failure() }
        var result = [AudioObjectID](repeating: 0, count: Int(size / stride))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &result) == noErr,
              size == result.count * Int(stride) else { throw Failure() }
        return result
    }
}
