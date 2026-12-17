enum HatStyle: String, CaseIterable, Identifiable {
    case classic, frost, elf, nordic, stars, ushanka

    var id: String { rawValue }
    var tile: String { "Tile-" + rawValue }
    var title: String {
        switch self {
        case .classic: return "Классика"
        case .frost: return "Иней"
        case .elf: return "Эльф"
        case .nordic: return "Север"
        case .stars: return "Звездочёт"
        case .ushanka: return "Ушанка"
        }
    }
}
