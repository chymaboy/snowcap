import AudioToolbox
import CoreAudio
import AVFoundation
import os

struct MusicError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// One AUHAL bound to exactly one device and one direction. No system route changes.
final class MusicPort {
    enum Direction {
        case capture(VoiceBuffer)
        case play(MusicMix.Output)
    }

    private let unit: AudioUnit
    private let direction: Direction
    private let id: AudioDeviceID
    private let name: String
    private static let capacity = 16_384
    private let scratch: UnsafeMutablePointer<Float>?
    private let lastSuccess = OSAllocatedUnfairLock(initialState: UInt64(0))
    private var running = false

    static func seconds(_ time: UInt64 = AudioGetCurrentHostTime()) -> Double {
        Double(AudioConvertHostTimeToNanos(time)) * 1e-9
    }

    init(id: AudioDeviceID, name: String, rate: Double, direction: Direction) throws {
        var desc = AudioComponentDescription(componentType:kAudioUnitType_Output,
                                             componentSubType:kAudioUnitSubType_HALOutput,
                                             componentManufacturer:kAudioUnitManufacturer_Apple,
                                             componentFlags:0, componentFlagsMask:0)
        var instance: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &desc),
              AudioComponentInstanceNew(component, &instance) == noErr, let instance else {
            throw MusicError("Не удалось создать аудиопоток для \(name).")
        }
        self.id = id
        self.name = name
        self.unit = instance
        self.direction = direction
        let input: Bool
        if case .capture = direction { input = true } else { input = false }
        scratch = input ? .allocate(capacity:Self.capacity) : nil
        scratch?.initialize(repeating:0, count:Self.capacity)

        try set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(input ? 1 : 0))
        try set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(input ? 0 : 1))
        try set(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, id)
        let bus: AudioUnitElement = input ? 1 : 0
        var hardware = AudioStreamBasicDescription()
        var bytes = UInt32(MemoryLayout.size(ofValue:hardware))
        try check(AudioUnitGetProperty(unit,kAudioUnitProperty_StreamFormat,
                                      input ? kAudioUnitScope_Input : kAudioUnitScope_Output,
                                      bus,&hardware,&bytes))
        guard hardware.mSampleRate == rate, hardware.mChannelsPerFrame > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate:rate,
                                        channels:input ? 1 : min(2,hardware.mChannelsPerFrame)) else {
            throw MusicError("Изменился формат \(name). Проверь настройки звука и попробуй снова.")
        }
        try set(kAudioUnitProperty_StreamFormat, input ? kAudioUnitScope_Output : kAudioUnitScope_Input,
                bus, format.streamDescription.pointee)
        let callback = AURenderCallbackStruct(inputProc:{ ref, flags, time, _, n, buffers in
            Unmanaged<MusicPort>.fromOpaque(ref).takeUnretainedValue()
                .process(flags, time, n, buffers)
        }, inputProcRefCon:Unmanaged.passUnretained(self).toOpaque())
        if input {
            try set(kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback)
        } else {
            try set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, callback)
        }
        try check(AudioUnitInitialize(unit))
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr {
            throw MusicError("Не удалось подключить \(name) (код \(status)). Проверь устройство и доступ к микрофону.")
        }
    }

    private func set<T>(_ key: AudioUnitPropertyID, _ scope: AudioUnitScope,
                        _ bus: AudioUnitElement, _ value: T) throws {
        try withUnsafePointer(to:value) {
            try check(AudioUnitSetProperty(unit,key,scope,bus,$0,UInt32(MemoryLayout<T>.size)))
        }
    }

    private var bound: Bool {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioUnitGetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,
                                    kAudioUnitScope_Global,0,&device,&size) == noErr && device == id
    }

    func start() throws {
        guard bound else { throw MusicError("Устройство \(name) недоступно.") }
        try check(AudioOutputUnitStart(unit))
        running = true
    }

    var healthy: Bool {
        guard running, bound, let stamp = lastSuccess.withLock({ $0 == 0 ? nil : $0 }) else { return false }
        return Self.seconds() - Self.seconds(stamp) < 1.5
    }

    func stop() {
        if running { AudioOutputUnitStop(unit); running = false }
    }

    deinit {
        stop()
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        scratch?.deallocate()
    }

    // Only the audio thread touches each port's sample storage while the unit is running.
    private func process(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                         _ time: UnsafePointer<AudioTimeStamp>, _ n: UInt32,
                         _ buffers: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        let frames = Int(n)
        guard frames > 0, frames <= Self.capacity else { return kAudioUnitErr_TooManyFramesToProcess }
        let bytes = frames * MemoryLayout<Float>.size
        switch direction {
        case .capture(let fifo):
            guard let scratch else { return kAudio_ParamError }
            var list = AudioBufferList(mNumberBuffers:1,
                                       mBuffers:AudioBuffer(mNumberChannels:1,
                                                            mDataByteSize:UInt32(bytes),mData:scratch))
            let status = AudioUnitRender(unit,flags,time,1,n,&list)
            guard status == noErr else { return status }
            guard list.mBuffers.mDataByteSize == bytes else { return kAudio_ParamError }
            fifo.push(scratch,frames:frames)
        case .play(let mix):
            guard let buffers else { return kAudio_ParamError }
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard list.count > 0, let left = list[0].mData else { return kAudio_ParamError }
            for b in list {
                guard b.mNumberChannels == 1, b.mDataByteSize >= bytes, b.mData != nil else {
                    return kAudio_ParamError
                }
            }
            let host = time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : AudioGetCurrentHostTime()
            mix.render(into:left.assumingMemoryBound(to:Float.self), frames:frames, at:Self.seconds(host))
            for i in 1..<list.count {
                list[i].mData?.copyMemory(from:left,byteCount:bytes)
            }
        }
        lastSuccess.withLockIfAvailable { $0 = AudioGetCurrentHostTime() }
        return noErr
    }
}
