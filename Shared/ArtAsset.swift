enum ArtAsset: String, CaseIterable {
    case deskHero = "DeskHero"
    case deckTwine = "DeckTwine"
    case paperGrain = "PaperGrain"
    case cardStock = "CardStock"
    case cardFan = "CardFan"
    case scanBook = "ScanBook"
    case printKit = "PrintKit"
    case studyTabs = "StudyTabs"
    case widgetPaper = "WidgetPaper"
    case widgetCards = "WidgetCards"

    var isThumbnail: Bool { self == .widgetPaper || self == .widgetCards }
}
