import Foundation

enum SurfaceKind: String, Codable, CaseIterable {
    case window, dock, icon, widget, menuBar, ground

    var label: String {
        switch self {
        case .window: return "Windows"
        case .dock: return "Dock"
        case .icon: return "Desktop icons"
        case .widget: return "Widgets"
        case .menuBar: return "Menu bar"
        case .ground: return "Screen edge"
        }
    }

    var capacity: CGFloat {
        switch self {
        case .dock, .ground: return 26
        case .menuBar: return 4
        case .icon: return 9
        default: return 15
        }
    }
}

struct WinterOptions: Codable, Equatable {
    var surfaces = Set(SurfaceKind.allCases)
    var pushing = true
    var icicles = true
    var snowman = true
    var snowballs = true
    var automaticPlow = true
}
