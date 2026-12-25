import SwiftUI
import GameController

// The Controls window: a drawing of the controller, and one row per job
struct Buttons: View {
    @Bindable var i: Input
    @Environment(\.colorScheme) var scheme
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $i.device) { Text("Keyboard").tag(0); Text("Controller").tag(1) }.pickerStyle(.segmented).labelsHidden().frame(width: 240).padding(.top, edge)
            Drawing(i: i).padding(.top, 18)
            Status(i: i).frame(height: 24).padding(.horizontal, edge).padding(.top, 12).padding(.bottom, 14)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                column("SNES Controller", Array(0..<12)); Divider(); column("App", Array(12..<(i.device == 1 ? 23 : 22)))
            }.fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 16) {
                if i.device == 1 {
                    Picker("Match buttons by", selection: $i.map.byLabel) { Text("Position").tag(false); Text("Letter").tag(true) }.font(.subheadline).fixedSize().help("Position: the right button is A, as on a SNES controller. Letter: the button marked A is A, wherever it is")
                    Toggle("Left stick as D-pad", isOn: $i.map.stick).toggleStyle(.checkbox)
                }
                Spacer(minLength: 0)
                Button("Set All…") { i.startAll() }.help("Go through the twelve SNES buttons, one after the other")
                Button("Reset") { i.reset() }.help(i.device == 0 ? "Put all keys back to the defaults" : "Put all controller settings back to the defaults")
            }.controlSize(.small).padding(.horizontal, edge).frame(height: 48)
        }.frame(width: 680).background(Color(nsColor: .windowBackgroundColor))
    }
    func column(_ t: String, _ l: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(l, id: \.self) { Job(i: i, j: $0) }
        }.padding(.horizontal, edge - 8).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
struct Status: View {
    @Bindable var i: Input
    var body: some View {
        HStack(spacing: 8) {
            if let j = i.catching {
                Text(i.device == 0 ? "Press a key for \(Text(title(j)).bold())" : i.pad == nil && i.pretend == nil ? "Connect a controller first" : "Press a button for \(Text(title(j)).bold())").foregroundStyle(Color.accentColor)
                Button("Cancel") { i.stop() }.controlSize(.small).help("Escape does the same")
            } else if !i.note.isEmpty {
                Text(i.note); if i.before != nil { Button("Undo") { i.undo() }.controlSize(.small) }
            } else if i.device == 0 { Text("Click a button to change its key. Press keys to try them.").foregroundStyle(.secondary) }
            else if let n = i.pretend ?? i.pad?.vendorName {
                Image(systemName: "gamecontroller.fill").foregroundStyle(.secondary); Text(n)
                if let b = i.pad?.battery, b.batteryState != .unknown, b.batteryLevel > 0 { Label("\(Int((b.batteryLevel * 100).rounded()))%", systemImage: b.batteryState == .charging ? "battery.100percent.bolt" : "battery.\([0, 25, 50, 75, 100].last { Float($0) <= b.batteryLevel * 100 + 12 } ?? 0)percent").foregroundStyle(.secondary) }
            } else { Image(systemName: "gamecontroller").foregroundStyle(.secondary); Text("No controller connected. Plug one in, or pair it in Bluetooth settings.").foregroundStyle(.secondary) }
        }.font(.callout).lineLimit(1)
    }
}
func title(_ j: Int) -> String { j == comboJob ? "the combo button" : jobs[j].name }
struct Job: View {
    @Bindable var i: Input; let j: Int
    @State var over = false
    var body: some View {
        let on = i.held.values.contains(j), wait = i.catching == j, l = i.map.inputs(j, i.device), names = i.device == 0 && l == ["56", "60"] ? ["Shift"] : l.map(i.name)
        HStack(spacing: 6) {
            Button { i.start(j) } label: { Text(jobs[j].name).lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .accessibilityLabel(jobs[j].name).accessibilityValue(l.isEmpty ? "Not set" : names.joined(separator: " or ")).accessibilityHint("Changes the \(i.device == 0 ? "key" : "button")")
            Button { i.clear(j) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(on ? Color.white : .secondary) }.opacity(!l.isEmpty && (over || wait) ? 1 : 0).disabled(l.isEmpty).accessibilityLabel("Clear \(jobs[j].name)").accessibilityHidden(l.isEmpty).help("Clear")
            Button { i.start(j) } label: {
                HStack(spacing: 6) {
                    if wait { Text(i.device == 0 ? "Press a key" : "Press a button").foregroundStyle(Color.accentColor) }
                    else if l.isEmpty { Text("Not set").foregroundStyle(.tertiary) }
                    else if i.device == 0 { ForEach(names, id: \.self) { Text($0).padding(.horizontal, 7).frame(minWidth: 24, minHeight: 20).background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.white.opacity(0.25) : .primary.opacity(0.08))) } }
                    else { ForEach(l, id: \.self) { x in HStack(spacing: 4) { ForEach(Array(i.symbols(x).enumerated()), id: \.offset) { n, s in if n > 0 { Text("+").foregroundStyle(on ? Color.white : .secondary) }; Image(systemName: s).font(.system(size: 15)).frame(minWidth: 22) } } } }
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.accessibilityHidden(true).help(j == comboJob ? "Hold it, then press another button for more to do" : names.joined(separator: " or "))
        }.buttonStyle(.plain).padding(.horizontal, 8).frame(height: 26).foregroundStyle(on ? Color.white : .primary)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : wait ? .accentColor.opacity(0.15) : over ? .primary.opacity(0.06) : .clear)).onHover { over = $0 }
    }
}

// ---------------------------------------------------------------- the drawing, made of plain shapes
struct Drawing: View {
    @Bindable var i: Input
    @Environment(\.colorScheme) var scheme
    var dark: Bool { scheme == .dark }
    var shell: Color { Color(white: dark ? 0.27 : 0.9) }
    var well: Color { Color(white: dark ? 0.21 : 0.82) }
    var knob: Color { Color(white: dark ? 0.42 : 0.52) }
    static let body: Path = {
        let r = Path(ellipseIn: CGRect(x: 16, y: 26, width: 192, height: 192)), l = Path(ellipseIn: CGRect(x: 272, y: 26, width: 192, height: 192))
        return r.union(l).union(Path(roundedRect: CGRect(x: 100, y: 30, width: 280, height: 146), cornerRadius: 8))
    }()
    static let cross = Path(roundedRect: CGRect(x: 96, y: 78, width: 32, height: 88), cornerRadius: 6).union(Path(roundedRect: CGRect(x: 68, y: 106, width: 88, height: 32), cornerRadius: 6))
    var body: some View {
        ZStack(alignment: .topLeading) {
            part(8, "L", CGPoint(x: 112, y: 36), CGSize(width: 116, height: 64), RoundedRectangle(cornerRadius: 16), text: CGSize(width: 0, height: -21))
            part(9, "R", CGPoint(x: 368, y: 36), CGSize(width: 116, height: 64), RoundedRectangle(cornerRadius: 16), text: CGSize(width: 0, height: -21))
            Self.body.fill(LinearGradient(colors: [shell, shell.mix(dark)], startPoint: .top, endPoint: .bottom)).allowsHitTesting(false)
            Self.body.stroke(Color.primary.opacity(dark ? 0.12 : 0.14), lineWidth: 1).allowsHitTesting(false)
            Circle().fill(well).frame(width: 156, height: 156).position(x: 368, y: 122).allowsHitTesting(false)
            Circle().fill(well).frame(width: 116, height: 116).position(x: 112, y: 122).allowsHitTesting(false)
            Self.cross.fill(knob)
            ForEach(0..<4, id: \.self) { k in
                let d = [CGPoint(x: 0, y: -29), CGPoint(x: 0, y: 29), CGPoint(x: -29, y: 0), CGPoint(x: 29, y: 0)][k]
                part(k, "", CGPoint(x: 112 + d.x, y: 122 + d.y), CGSize(width: 30, height: 30), RoundedRectangle(cornerRadius: 6), icon: ["up", "down", "left", "right"][k], clear: true)
            }
            part(6, "X", CGPoint(x: 368, y: 80), CGSize(width: 42, height: 42), Circle())
            part(4, "A", CGPoint(x: 410, y: 122), CGSize(width: 42, height: 42), Circle())
            part(5, "B", CGPoint(x: 368, y: 164), CGSize(width: 42, height: 42), Circle())
            part(7, "Y", CGPoint(x: 326, y: 122), CGSize(width: 42, height: 42), Circle())
            part(11, "", CGPoint(x: 218, y: 112), CGSize(width: 38, height: 15), Capsule(style: .circular), turn: -50)
            part(10, "", CGPoint(x: 262, y: 112), CGSize(width: 38, height: 15), Capsule(style: .circular), turn: -50)
            Text("Select").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).position(x: 216, y: 144).accessibilityHidden(true)
            Text("Start").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).position(x: 260, y: 144).accessibilityHidden(true)
        }.frame(width: 480, height: 219)
    }
    func part<S: Shape>(_ j: Int, _ t: String, _ at: CGPoint, _ size: CGSize, _ shape: S, icon: String = "", text: CGSize = .zero, turn: Double = 0, clear: Bool = false) -> some View {
        Button { i.start(j) } label: { ZStack { if !t.isEmpty { Text(t).font(.system(size: 14, weight: .semibold, design: .rounded)).offset(text) }; if !icon.isEmpty { Image(systemName: "arrowtriangle.\(icon).fill").font(.system(size: 9)).opacity(0.7) } }.frame(width: size.width, height: size.height) }
            .buttonStyle(Part(shape: shape, base: clear ? .clear : knob, on: i.held.values.contains(j), wait: i.catching == j)).rotationEffect(.degrees(turn)).position(at)
            .accessibilityLabel(["Up", "Down", "Left", "Right"].contains(jobs[j].name) ? "D-pad \(jobs[j].name)" : "\(jobs[j].name) button").accessibilityHint("Changes what presses it").help(i.map.inputs(j, i.device).map(i.name).joined(separator: " or "))
    }
}
struct Part<S: Shape>: ButtonStyle {
    let shape: S, base: Color, on: Bool, wait: Bool
    @State var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(.white).background(shape.fill(on ? Color.accentColor : base)).overlay(shape.fill(Color.white.opacity(!on && (over || c.isPressed) ? 0.14 : 0)))
            .overlay(shape.stroke(Color.accentColor, lineWidth: 2.5).padding(-3.5).opacity(wait ? 1 : 0)).contentShape(shape).onHover { over = $0 }
    }
}
extension Color { func mix(_ dark: Bool) -> Color { Color(white: dark ? 0.23 : 0.86) } }

final class ButtonsWindow: NSWindow, NSWindowDelegate {
    let input: Input, mapping: (Bool) -> Void
    init(_ i: Input, _ m: @escaping (Bool) -> Void) {
        input = i; mapping = m
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        contentViewController = NSHostingController(rootView: Buttons(i: i)); title = "Controls"; isReleasedWhenClosed = false; delegate = self; center(); setFrameAutosaveName("controls")
    }
    override func sendEvent(_ e: NSEvent) { if !take(e) { super.sendEvent(e) } }
    // Keys light up here. Tab and Space still move around for people who use the Mac by keyboard
    func take(_ e: NSEvent) -> Bool {
        switch e.type {
        case .flagsChanged: input.flags(e.keyCode, e.modifierFlags.rawValue); return false
        case .keyDown where !e.modifierFlags.contains(.command):
            if e.keyCode == 53 { let was = input.catching != nil; input.stop(); return was }
            input.key(e.keyCode, true, again: e.isARepeat); return input.catching != nil || !(NSApp.isFullKeyboardAccessEnabled && [48, 49].contains(e.keyCode))
        case .keyUp: input.key(e.keyCode, false); return false
        default: return false
        }
    }
    func windowDidBecomeKey(_ n: Notification) { mapping(true) }
    func windowDidResignKey(_ n: Notification) { input.stop(); mapping(false) }
    func windowWillClose(_ n: Notification) { input.stop(); mapping(false) }
}
