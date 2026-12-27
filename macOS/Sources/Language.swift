// Purrsor has its own language preference, independent of the system locale.
enum AppLanguage: String, CaseIterable {
    case english = "en"
    case chinese = "zh-Hans"

    var nativeName: String { self == .english ? "English" : "简体中文" }

    func text(_ english: String, _ chinese: String) -> String {
        self == .english ? english : chinese
    }

    var aboutTitle: String { text("About Purrsor", "关于 Purrsor") }
    var checkUpdates: String { text("Check for Updates…", "检查更新…") }
    var dashboardTitle: String { text("Purrsor Dashboard", "Purrsor 控制面板") }
    var preview: String { text("Preview", "动作预览") }
    var keepArrow: String { text("Keep System Cursor", "保留系统箭头") }
    var enableCat: String { text("Enable Cat Cursor", "启用角色指针") }
    var sound: String { text("Sound", "音效") }
    var languageLabel: String { text("Language", "语言") }
    var loading: String { text("Show Loading for 4 Seconds", "加载 4 秒") }

    func name(_ cat: CatioStyle) -> String {
        switch cat {
        case .black: return text("Xiaohei", "小黑")
        case .doubao: return text("Doubao", "豆包")
        case .tiaotiao: return text("Tiaotiao", "跳跳")
        case .xiongxiong: return text("Xiongxiong", "熊熊")
        }
    }

    // Preserve the existing motion identifiers and the explicit preview order.
    func action(_ act: Act) -> String {
        if self == .chinese { return act.rawValue }
        switch act {
        case .idle: return "Stand"
        case .walk: return "Walk"
        case .run: return "Run"
        case .sit: return "Sit"
        case .load: return "Loading"
        case .lie: return "Lie Down"
        case .sleep: return "Sleep"
        case .wake: return "Wake Up"
        case .left: return "Left Click"
        case .right: return "Right Click"
        case .both: return "Both Paws"
        case .spin: return "Spin and Fall"
        case .purr: return "Purr and Turn"
        case .stretch: return "Stretch"
        case .meow: return "Meow"
        case .roll: return "Roll Over"
        case .yarn: return "Drag Yarn"
        }
    }
}
