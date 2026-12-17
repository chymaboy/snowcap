import SwiftUI
import Combine

extension HatStyle {
    var thumbnail: Image {
        if let image = NSImage(named:tile) { return Image(nsImage:image) }
        return Image(systemName:"snowflake")
    }
}

final class Controls: ObservableObject {
    @Published var style = HatStyle(rawValue:UserDefaults.standard.string(forKey:"hatStyle") ?? "") ?? .classic {
        didSet { UserDefaults.standard.set(style.rawValue, forKey:"hatStyle"); changed?() }
    }
    @Published var effect = UserDefaults.standard.object(forKey:"hatEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(effect, forKey:"hatEnabled"); changed?() }
    }
    @Published var snow = UserDefaults.standard.bool(forKey:"snowEnabled") {
        didSet { UserDefaults.standard.set(snow, forKey:"snowEnabled"); changed?() }
    }
    @Published var size = UserDefaults.standard.object(forKey:"hatSize") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(size, forKey:"hatSize"); changed?() }
    }
    @Published var height = UserDefaults.standard.double(forKey:"hatHeight") {
        didSet { UserDefaults.standard.set(height, forKey:"hatHeight"); changed?() }
    }
    @Published var state = "idle"
    var changed: (() -> Void)?
    var status: String {
        switch state {
        case "face": return "Лицо в кадре"
        case "looking": return "Ищу лицо"
        case "off": return snow ? "Только снег" : "Без эффектов"
        default: return "Камера выключена"
        }
    }
}

struct HatChoices: View {
    @Binding var style: HatStyle
    var body: some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:0),spacing:7),count:HatStyle.allCases.count),spacing:8) {
            ForEach(HatStyle.allCases) { hat in
                let selected = style == hat
                Button {
                    style = hat
                } label: {
                    VStack(spacing:6) {
                        hat.thumbnail.resizable().scaledToFit().frame(height:42)
                        Text(hat.title).font(.system(size:11,weight:.medium))
                            .lineLimit(1).minimumScaleFactor(0.78)
                    }
                    .padding(.horizontal,4).padding(.vertical,9)
                    .frame(maxWidth:.infinity)
                    .background(selected ? Color.mint.opacity(0.16) : Color.primary.opacity(0.065),
                                in:RoundedRectangle(cornerRadius:12))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius:12).strokeBorder(Color.mint,lineWidth:1.6)
                        }
                    }
                    .overlay(alignment:.topTrailing) {
                        if selected {
                            Image(systemName:"checkmark.circle.fill").font(.system(size:12))
                                .foregroundStyle(Color.black,Color.mint).padding(5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hat.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(hat.title)
            }
        }
    }
}

struct Header: View {
    @ObservedObject var model: Controls
    var body: some View {
        HStack(spacing:11) {
            HStack(spacing:7) {
                Circle().fill(model.state == "face" ? Color.mint : Color.secondary).frame(width:8,height:8)
                Text(model.status).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.layoutPriority(-1)
            Spacer(minLength:0)
            Toggle("Шапка", isOn:$model.effect).toggleStyle(.switch).tint(.teal).fixedSize()
            Toggle("Снег", isOn:$model.snow).toggleStyle(.switch).tint(.teal).fixedSize()
                .help("Включить или выключить падающий снег независимо от шапки")
            Divider().frame(height:21)
            HStack(spacing:10) {
                Text("Размер").fixedSize()
                Slider(value:$model.size,in:0.72...1.36).frame(width:95).accessibilityLabel("Размер шапки")
                Text("Высота").fixedSize().padding(.leading,2)
                Slider(value:$model.height,in:-0.16...0.22).frame(width:95).accessibilityLabel("Высота шапки")
                Button(action:{model.size=1; model.height=0}) {
                    Image(systemName:"arrow.uturn.backward")
                }.help("Вернуть исходный размер и высоту")
            }.disabled(!model.effect)
        }
        .controlSize(.regular).buttonStyle(.borderless)
        .padding(.horizontal,21).frame(height:54)
        .background(Color(nsColor:NSColor.windowBackgroundColor))
    }
}
