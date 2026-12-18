import AVFoundation
import Combine
import os

/// All AUHAL setup, health checks and shutdown happen on the same serial queue.
/// A cancelled permission request can never start a later session.
private final class MusicSession {
    private let queue = DispatchQueue(label:"local.snowcap.audio",qos:.userInitiated)
    private let cancelled = OSAllocatedUnfairLock(initialState:false)
    private var ports = [MusicPort]()
    private var timer: DispatchSourceTimer?
    private static let loop = JingleBells.render(sampleRate:MusicMix.songRate)

    private func open(_ device: MusicRoute.Device, _ direction: MusicPort.Direction) throws {
        ports.append(try MusicPort(id:device.id,name:device.name,rate:device.rate,direction:direction))
    }

    private func close() {
        timer?.cancel()
        timer = nil
        for port in ports.reversed() { port.stop() }
        ports.removeAll()
    }

    func stop(wait: Bool) {
        cancelled.withLock { $0 = true }
        if wait { queue.sync { self.close() } }
        else { queue.async { self.close() } }
    }

    func start(route: MusicRoute, ready: @escaping (MusicMix, VoiceBuffer) -> Void, failed: @escaping (String) -> Void) {
        queue.async { [self] in
            do {
                let loop = Self.loop
                guard !cancelled.withLock({ $0 }) else { return }
                let mix = MusicMix(song:loop,epoch:MusicPort.seconds())
                let voice = VoiceBuffer(inputRate:route.mic.rate,outputRate:route.cable.rate)
                // Never route mic samples to the monitor. The app does not open the
                // input side of the loopback device or capture meeting/system sound.
                try open(route.mic, .capture(voice))
                try open(route.monitor, .play(.init(mix,rate:route.monitor.rate)))
                try open(route.cable, .play(.init(mix,rate:route.cable.rate,voice:voice)))
                try verify(route)
                for port in ports {
                    guard !cancelled.withLock({ $0 }) else { close(); return }
                    try port.start()
                }
                try verify(route)
                let check = DispatchSource.makeTimerSource(queue:queue)
                check.schedule(deadline:.now()+2, repeating:2, leeway:.milliseconds(150))
                check.setEventHandler { [weak self] in
                    guard let self else { return }
                    do {
                        try self.verify(route)
                        guard self.ports.allSatisfy({ $0.healthy }) else {
                            throw MusicError("Пропал аудиопоток. Проверь микрофон и наушники, затем включи звук снова.")
                        }
                    } catch {
                        voice.setEnabled(false)
                        self.close()
                        failed(error.localizedDescription)
                    }
                }
                timer = check
                check.resume()
                ready(mix,voice)
            } catch { close(); failed(error.localizedDescription) }
        }
    }

    private func verify(_ expected: MusicRoute) throws {
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,
              try MusicRoute.current() == expected else {
            throw MusicError("Поменялись аудиоустройства или доступ к ним. Проверь настройки и включи звук снова.")
        }
    }
}

final class MusicController: ObservableObject {
    @Published private(set) var route: MusicRoute?
    @Published private(set) var error: String?
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published var paused = false { didSet { applyGain() } }
    @Published var volume = 0.25 { didSet { applyGain() } }
    private var session: MusicSession?
    private var mix: MusicMix?
    private var microphone: VoiceBuffer?
    private var snapshot = 0

    private func applyGain() { mix?.setMusic(on:!paused,volume:volume) }

    // Only inspect device properties here. Opening the window never opens the mic.
    func inspect(start: Bool = false) {
        guard session == nil, !starting else { return }
        if start { starting = true; error = nil }
        snapshot += 1
        let request = snapshot
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { try MusicRoute.current() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.snapshot == request else { return }
                switch result {
                case .failure(let issue):
                    self.route = nil
                    self.error = issue.localizedDescription
                    self.starting = false
                case .success(let devices):
                    if self.route == nil { self.error = nil }
                    self.route = devices
                    if start { self.requestMicrophone(devices) }
                }
            }
        }
    }

    private func requestMicrophone(_ devices: MusicRoute) {
        let run = MusicSession()
        session = run
        AVCaptureDevice.requestAccess(for:.audio) { [weak self,weak run] allowed in
            DispatchQueue.main.async {
                guard let self, let run, self.session === run else { return }
                guard allowed else {
                    self.stop()
                    self.error = "Разреши микрофон для «Шапки Камера» в настройках macOS → Конфиденциальность и безопасность → Микрофон."
                    return
                }
                run.start(route:devices,ready:{ [weak self,weak run] mix, voice in
                    DispatchQueue.main.async {
                        guard let self, let run, self.session === run else { return }
                        self.mix = mix
                        self.microphone = voice
                        self.paused = false
                        self.active = true
                        self.starting = false
                        voice.setEnabled(true)
                    }
                },failed:{ [weak self,weak run] reason in
                    DispatchQueue.main.async {
                        guard let self, let run, self.session === run else { return }
                        self.stop()
                        self.error = reason
                    }
                })
            }
        }
    }

    func stop(wait: Bool = false) {
        snapshot += 1
        microphone?.setEnabled(false)
        microphone = nil
        mix?.setMusic(on:false,volume:0)
        mix = nil
        session?.stop(wait:wait)
        session = nil
        starting = false
        active = false
        paused = false
    }
}
