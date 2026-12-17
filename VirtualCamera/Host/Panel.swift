import AppKit
import AVFoundation
import SwiftUI
import Combine

/// The AVFoundation session uses only the built-in camera. Selecting an
/// arbitrary default here could feed the virtual device back into itself.
private final class Feed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label:"local.snowcap.capture",qos:.userInitiated)
    private var capture: AVCaptureSession?
    private var composer: Composer?
    private var sink: CameraSink?
    private var lastFrame = 0.0
    private var lastState: String?
    private var previewVisible = false
    private let previewSlot = DispatchSemaphore(value:1)
    var image: ((CVPixelBuffer)->Void)?
    var state: ((String)->Void)?
    var error: ((String)->Void)?
    var ready: (() -> Void)?

    func start(on:Bool,snow:Bool,size:Double,height:Double,style:HatStyle) {
        queue.async { [self] in
            do {
                guard let directory = Bundle.main.resourceURL
                else { throw FeedError.message("Не найдена папка с шапками.") }
                let c = try Composer(directory:directory)
                composer=c
                c.effect=on; c.snow=snow; c.size=size; c.height=height; c.style=style
                sink = try CameraSink(target:.virtualCamera4Mac)
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.unspecified)
                else { throw FeedError.message("Не найдена встроенная камера MacBook.") }
                let session = AVCaptureSession()
                let source = try AVCaptureDeviceInput(device:device)
                guard session.canAddInput(source) else { throw FeedError.message("Камера занята. Закрой другие программы, использующие камеру.") }
                session.addInput(source)
                if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                let frames = AVCaptureVideoDataOutput()
                frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
                frames.alwaysDiscardsLateVideoFrames=true
                frames.setSampleBufferDelegate(self,queue:queue)
                guard session.canAddOutput(frames) else {throw FeedError.message("Не удалось настроить видеопоток.")}
                session.addOutput(frames)
                capture=session
                session.startRunning()
                guard session.isRunning else {throw FeedError.message("Камера не запустилась. Проверь доступ к камере в macOS.")}
            } catch { failure(error) }
        }
    }

    private func failure(_ e:Error) {
        close()
        error?(e.localizedDescription)
    }
    private func close() {
        capture?.stopRunning()
        capture=nil
        sink?.close()
        sink=nil
        composer=nil
    }
    func stop() { queue.async {self.close()} }
    func setPreviewVisible(_ visible:Bool) {
        queue.async { self.previewVisible=visible }
    }
    func change(on:Bool,snow:Bool,size:Double,height:Double,style:HatStyle) {
        queue.async { [self] in
            composer?.effect=on; composer?.snow=snow; composer?.size=size; composer?.height=height; composer?.style=style
        }
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection) {
        guard let sink,let composer,let input=CMSampleBufferGetImageBuffer(sample) else { return }
        let now=ProcessInfo.processInfo.systemUptime
        guard now-lastFrame >= 0.028 else { return }
        lastFrame=now
        do {
            let frame=try composer.compose(input,now:now)
            if try sink.send(frame), let notify=ready { ready=nil;notify() }
            let current = composer.effect ? (composer.seesFace ? "face":"looking") : "off"
            if current != lastState {
                lastState=current
                state?(current)
            }
            // Never wait on the UI or prepare a second preview while one is pending.
            guard previewVisible, let image, previewSlot.wait(timeout:.now()) == .success else { return }
            DispatchQueue.main.async { [previewSlot] in
                defer { previewSlot.signal() }
                image(frame)
            }
        } catch { failure(error) }
    }
}

final class VirtualPanel:ObservableObject {
    @Published var driverVisible = false
    @Published private(set) var previewVisible=true
    fileprivate let frames=PreviewFrames()
    func setPreviewVisible(_ visible:Bool) {
        guard visible != previewVisible else {return}
        previewVisible=visible
        producer?.setPreviewVisible(visible)
        if !visible { frames.clear() }
    }
    func checkDriver() {
        guard !active else { return }
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let visible = CameraSink.driverVisible
            DispatchQueue.main.async {
                guard let self, !self.active else {return}
                if visible && !self.driverVisible { self.message=nil }
                self.driverVisible = visible
            }
        }
    }
    @Published var active=false
    @Published var connected=false
    @Published var message:String?
    private var producer:Feed?
    private let model: Controls
    init(_ controls:Controls){ model=controls }
    func change(){producer?.change(on:model.effect,snow:model.snow,size:model.size,height:model.height,style:model.style)}
    func start(){
        guard !active else {return}
        let engine=Feed()
        active=true
        producer=engine
        message=nil
        engine.error={ [weak self,weak engine] text in
            DispatchQueue.main.async {
                guard let self,let engine,self.producer === engine else {return}
                self.stop();self.message=text
            }
        }
        engine.ready={ [weak self,weak engine] in
            DispatchQueue.main.async {
                guard let self,let engine,self.producer === engine else {return}
                self.connected=true
            }
        }
        engine.state={ [weak self,weak engine] state in
            DispatchQueue.main.async {
                guard let self,let engine,self.producer === engine else {return}
                self.model.state=state
            }
        }
        engine.image={ [weak self,weak engine] frame in
            guard let self,let engine,self.producer === engine,self.previewVisible else {return}
            self.frames.present(frame)
        }
        engine.setPreviewVisible(previewVisible)
        AVCaptureDevice.requestAccess(for:.video){ [weak self,weak engine] granted in
            DispatchQueue.main.async {
                guard let self,let engine,self.producer === engine else {return}
                guard granted else {
                    self.stop()
                    self.message="Разреши камеру для «Шапки» в системных настройках конфиденциальности macOS."
                    return
                }
                engine.start(on:self.model.effect,snow:self.model.snow,size:self.model.size,height:self.model.height,style:self.model.style)
                DispatchQueue.main.asyncAfter(deadline:.now()+10){[weak self,weak engine] in
                    guard let self,let engine,self.producer === engine,!self.connected else {return}
                    self.stop()
                    self.message="Кадры не поступают. Проверь расширение VirtualCamera4Mac и доступ к камере MacBook."
                }
            }
        }
    }
    func stop(){
        producer?.stop();producer=nil
        active=false;connected=false;frames.clear();message=nil
        model.state="idle"
    }
}

struct CameraPage:View {
    @ObservedObject var panel:VirtualPanel
    @ObservedObject var controls:Controls
    private let checks=Timer.publish(every:4,on:.main,in:.common).autoconnect()
    var body: some View {
        HStack(spacing:32) {
            VStack(spacing:16) {
                RoundedRectangle(cornerRadius:20).fill(Color.white.opacity(0.055))
                    .aspectRatio(16/9,contentMode:.fit)
                    .overlay {
                        if panel.active && panel.previewVisible {
                            LivePreview(frames:panel.frames)
                            if !panel.connected { ProgressView().controlSize(.large).colorScheme(.dark) }
                        } else if !panel.active && panel.previewVisible {
                            if controls.effect {
                                controls.style.thumbnail.resizable().scaledToFit().padding(32)
                            } else if !controls.snow {
                                Label("Без эффектов",systemImage:"video").foregroundStyle(.secondary)
                            }
                            if controls.snow { SnowPreview() }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius:20))
                HatChoices(style:$controls.style)
            }
            VStack(alignment:.leading,spacing:14) {
                Label(panel.connected ? "Идёт передача" : panel.active ? "Подключение…" : "Передача выключена",systemImage:panel.connected ? "video.fill":"video.slash")
                    .foregroundStyle(Color.mint)
                Text("Виртуальная камера").font(.system(size:31,weight:.bold))
                if !panel.driverVisible && !panel.active {
                    Label("Первый запуск",systemImage:"camera.badge.ellipsis").foregroundStyle(Color.orange)
                    Text("В строке меню Mac нажми значок камеры с тремя точками и выбери Install / Activate. Затем разреши расширение камеры в настройках macOS.")
                        .fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Button("Запустить драйвер") {
                            NSWorkspace.shared.open(URL(fileURLWithPath:"/Applications/VirtualCamera4Mac.app"))
                        }
                        Button("Настройки") {
                            if let url=URL(string:"x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                } else {
                    Text("В приложении «Толк» нажми стрелку возле значка камеры и выбери").font(.system(size:15))
                }
                Text("VirtualCamera4Mac").font(.system(size:19,weight:.semibold,design:.monospaced))
                    .textSelection(.enabled).foregroundStyle(Color.mint)
                if panel.driverVisible || panel.active {
                    Text("Окно можно свернуть. Микрофон настраивается в Толке.").foregroundStyle(.secondary)
                }
                if let message=panel.message {
                    Text(message).font(.system(size:13)).foregroundStyle(Color.orange).fixedSize(horizontal:false,vertical:true)
                }
                Button(action:{ if panel.active { panel.stop() } else { panel.start() } }) {
                    Text(panel.active ? "Остановить передачу":"Включить камеру").frame(maxWidth:.infinity)
                }.buttonStyle(.borderedProminent).tint(panel.active ? Color.red : Color.teal).controlSize(.large)
            }.frame(width:309,alignment:.leading)
        }
        .onAppear { panel.checkDriver() }
        .onReceive(checks) { _ in panel.checkDriver() }
        .padding(35).frame(maxWidth:.infinity,maxHeight:.infinity)
        .foregroundStyle(Color.white).background(Color(red:0.045,green:0.135,blue:0.124)).colorScheme(.dark)
    }
}
