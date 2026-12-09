import SwiftUI
import ServiceManagement

final class Conditions: ObservableObject {
    @Published var paused = false
    @Published var routeReady = false
    @Published var snowmanCount = 0
    @Published var canBuild = false
    @Published var dockRoute = false
    @Published var loginEnabled = false
    @Published var loginNeedsApproval = false
    @Published var loginError: String?
    @Published var options: WinterOptions {
        didSet {
            if let data = try? JSONEncoder().encode(options) { defaults.set(data,forKey:"WinterOptions") }
        }
    }
    @Published var dockDetected = false
    @Published var iconCount = 0
    @Published var widgetCount = 0
    @Published var dockAuthorized = false
    @Published var intensity: Intensity {
        didSet { defaults.set(intensity.rawValue, forKey: "SnowfallIntensity") }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = defaults.data(forKey:"WinterOptions").flatMap { try? JSONDecoder().decode(WinterOptions.self,from:$0) } ?? WinterOptions()
        intensity = defaults.string(forKey: "SnowfallIntensity").flatMap(Intensity.init(rawValue:)) ?? .normal
    }
}

struct FieldControls: View {
    @ObservedObject var conditions: Conditions
    let locateDock: () -> Void
    let sendPlow: () -> Void
    let buildSnowman: () -> Void
    let login: (Bool) -> Void
    let quit: () -> Void
    @State private var details = false
    private let ink = Color(red: 0.12, green: 0.23, blue: 0.23)
    private let paper = Color(red: 0.975, green: 0.97, blue: 0.945)
    private let fir = Color(red: 0.18, green: 0.32, blue: 0.31)

    var body: some View {
        VStack(spacing: 0) {
            if details {
                settings
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        mainPage
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Rectangle().fill(ink.opacity(0.14)).frame(height: 1)
            HStack {
                Button {
                    conditions.paused.toggle()
                } label: {
                    Label(conditions.paused ? "Resume snowfall" : "Pause snowfall",
                          systemImage: conditions.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.vertical, 6)
                }
                .keyboardShortcut(.space, modifiers: [])
                Spacer()
                Button("Quit", action: quit)
                    .font(.system(size: 13))
                    .keyboardShortcut("q")
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 21).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ink)
        .background(paper)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .preferredColorScheme(.light)
    }
    private var buildTitle: String {
        switch conditions.snowmanCount {
        case 0: return "Build snowman"
        case 1: return "Build second"
        default: return "2 snowmen"
        }
    }

    @ViewBuilder private var mainPage: some View {
        ZStack(alignment: .leading) {
            Image("WinterPlate").resizable().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Rimefinch")
                    .font(.system(size: 41, weight: .medium, design: .serif))
                    .tracking(-1.9)
                HStack(spacing: 6) {
                    Circle().fill(conditions.paused ? Color.gray : Color(red: 0.98, green: 0.75, blue: 0.49))
                        .frame(width: 6, height: 6)
                    Text(conditions.paused ? "Snowfall paused" : "Snow is falling")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, 21)
            .offset(y: -8)
        }
        .frame(height: 156)

        VStack(alignment: .leading, spacing: 13) {
            Text("Snowfall intensity").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 7) {
                ForEach(Array(Intensity.allCases.enumerated()), id: \.element) { index, mode in
                    let selected = conditions.intensity == mode
                    Button {
                        conditions.intensity = mode
                    } label: {
                        VStack(spacing: 6) {
                            FlurryMark(density: index).frame(width: 28, height: 19)
                            Text(mode.rawValue).font(.system(size: 12, weight: selected ? .semibold : .medium))
                        }
                        .foregroundStyle(selected ? .white : ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 59)
                        .background(selected ? fir : paper, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ink.opacity(selected ? 0 : 0.19)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.rawValue)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 17)
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Winter visitors").font(.system(size:14,weight:.semibold))
                Spacer()
                Text(conditions.routeReady ? (conditions.dockRoute ? "On the Dock" : "At the screen edge") : "No visible route")
                    .font(.system(size:11)).foregroundStyle(ink.opacity(0.72))
            }
            HStack(spacing:8) {
                action("Send plow",symbol:"truck.box",run:sendPlow)
                    .disabled(conditions.paused || !conditions.routeReady)
                action(buildTitle,symbol:"snowman",run:buildSnowman)
                    .disabled(conditions.paused || !conditions.canBuild || !conditions.options.snowman)
            }
            Toggle(isOn: $conditions.options.automaticPlow) {
                Text("Automatic snowplow")
                Spacer()
            }
            .toggleStyle(.switch).controlSize(.small).tint(fir)
            .font(.system(size: 13, weight: .medium))
            Button { details = true } label: {
                HStack {
                    Image(systemName:"slider.horizontal.3"); Text("Effects and surfaces")
                    Spacer(); Image(systemName:"chevron.right").font(.caption)
                }
                .contentShape(Rectangle()).frame(height:28)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal,20).padding(.bottom,10)
    }

    private func action(_ title: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action:run) {
            Label(title,systemImage:symbol)
                .font(.system(size:12,weight:.semibold)).frame(maxWidth:.infinity,minHeight:30)
        }.buttonStyle(.bordered)
    }

    private func effect(_ title: String, _ key: WritableKeyPath<WinterOptions,Bool>) -> some View {
        Toggle(title,isOn:Binding(get:{conditions.options[keyPath:key]},set:{conditions.options[keyPath:key] = $0}))
    }

    private var settings: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Button { details = false } label: { Image(systemName:"chevron.left") }
                    .accessibilityLabel("Back to snowfall").buttonStyle(.plain)
                Text("Effects and surfaces").font(.system(size:20,weight:.medium,design:.serif))
                Spacer()
            }.padding(18)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    effect("Push snow with the pointer",\.pushing)
                    effect("Window icicles",\.icicles)
                    effect("Snowmen",\.snowman)
                    effect("Thrown snowballs",\.snowballs).disabled(!conditions.options.snowman)
                    Divider().padding(.vertical,2)
                    Text("Snow settles on").font(.system(size:14,weight:.semibold))
                    ForEach(SurfaceKind.allCases,id:\.self) { kind in
                        Toggle(kind.label,isOn:Binding(get:{ conditions.options.surfaces.contains(kind) },set:{ on in
                            if on { conditions.options.surfaces.insert(kind) } else { conditions.options.surfaces.remove(kind) }
                        }))
                        if conditions.options.surfaces.contains(kind) {
                            if kind == .icon && !conditions.dockAuthorized {
                                Text("Allow Accessibility to find folders and files on your desktop.").font(.caption)
                            } else if kind == .icon && !conditions.paused {
                                Text("Desktop items detected: \(conditions.iconCount)").font(.caption)
                            } else if kind == .widget && !conditions.paused {
                                Text("Widgets detected: \(conditions.widgetCount)").font(.caption)
                            }
                        }
                    }
                    if !conditions.dockAuthorized && (conditions.options.surfaces.contains(.icon) ||
                        (conditions.options.surfaces.contains(.dock) && !conditions.dockDetected)) {
                        Button("Allow icon and Dock detection…",action:locateDock).buttonStyle(.link)
                    }
                    Divider().padding(.vertical,2)
                    Toggle("Open at login",isOn:Binding(get:{conditions.loginEnabled},set:login))
                    if conditions.loginNeedsApproval {
                        Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
                    }
                    if let error = conditions.loginError { Text(error).font(.caption) }
                }.toggleStyle(.switch).controlSize(.mini).tint(fir).font(.system(size:12))
                 .padding(.horizontal,20).padding(.vertical,13)
            }
        }
    }

}

private struct FlurryMark: View {
    var density: Int
    var body: some View {
        Canvas { context, _ in
            let dots = [CGPoint(x: 12, y: 5), CGPoint(x: 18, y: 13), CGPoint(x: 6, y: 15),
                        CGPoint(x: 24, y: 4), CGPoint(x: 3, y: 6), CGPoint(x: 12, y: 11),
                        CGPoint(x: 24, y: 16), CGPoint(x: 17, y: 2)]
            for (i, dot) in dots.prefix([2, 5, 8][density]).enumerated() {
                let r = i.isMultiple(of: 2) ? 1.8 : 1.45
                context.fill(Path(ellipseIn: CGRect(x: dot.x - r, y: dot.y - r, width: 2*r, height: 2*r)),
                             with: .foreground)
            }
        }
        .accessibilityHidden(true)
    }
}
