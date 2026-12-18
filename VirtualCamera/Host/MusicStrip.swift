import SwiftUI

struct MusicStrip: View {
    @ObservedObject var model: MusicController

    private var buttonLabel: String {
        if model.starting { return "Отменить подключение" }
        return model.active ? "Выключить звук" : "Включить микрофон и музыку"
    }

    private var hint: String {
        if model.starting { return "Подключаю микрофон и наушники…" }
        if model.active {
            if model.paused || model.volume == 0 { return "Микрофон включён. Сейчас передаётся только голос." }
            return "Микрофон включён. В Толке включи «Студийный звук»."
        }
        return "В наушниках — музыка, в Толке — голос и музыка."
    }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:16) {
                Label("Jingle Bells",systemImage:"music.note.list")
                    .font(.system(size:17,weight:.semibold)).foregroundStyle(.mint)
                if model.active {
                    Button { model.paused.toggle() } label: {
                        Image(systemName:model.paused ? "play.fill" : "pause.fill").frame(width:24)
                    }
                    .help(model.paused ? "Возобновить музыку" : "Пауза только для музыки. Голос останется в эфире.")
                    .accessibilityLabel(model.paused ? "Возобновить музыку" : "Приостановить музыку")
                }
                Spacer(minLength:0)
                HStack(spacing:8) {
                    Image(systemName:model.volume == 0 || model.paused ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(.secondary).frame(width:20)
                    Slider(value:$model.volume,in:0...1)
                        .accessibilityLabel("Громкость музыки для всех")
                        .tint(.mint).frame(minWidth:90,idealWidth:165,maxWidth:200)
                    Text("\(Int((model.volume*100).rounded())) %").monospacedDigit().frame(width:48,alignment:.trailing)
                }
                .help("Меняет только громкость мелодии у тебя и участников встречи")
                Button {
                    if model.active || model.starting { model.stop() }
                    else { model.inspect(start:true) }
                } label: {
                    Label(buttonLabel,systemImage:model.active || model.starting ? "mic.slash.fill" : "mic.fill")
                        .frame(maxWidth:.infinity)
                }
                .buttonStyle(.borderedProminent).tint(model.active ? .red : .teal)
                .controlSize(.large).frame(width:309).padding(.leading,16)
            }
            if let error = model.error {
                Text(error).foregroundStyle(.orange).lineLimit(2).fixedSize(horizontal:false,vertical:true)
            } else {
                HStack(spacing:16) {
                    Text(hint).foregroundStyle(model.active ? Color.mint : Color.secondary)
                        .lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    if let route = model.route {
                        (Text("Микрофон в Толке — ") + Text(route.cable.name).bold().foregroundColor(.mint))
                            .frame(width:309).textSelection(.enabled)
                            .help("Голос — \(route.mic.name)\nМузыка для тебя — \(route.monitor.name)\nГолос и музыка — \(route.cable.name)")
                    }
                }
            }
        }
        .font(.system(size:13)).padding(.horizontal,35).padding(.vertical,14)
        .frame(maxWidth:.infinity,minHeight:92)
        .background(Color(red:0.035,green:0.106,blue:0.102))
        .overlay(alignment:.top) { Divider() }
        .colorScheme(.dark)
        .onAppear { model.inspect() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            model.inspect()
        }
    }
}
