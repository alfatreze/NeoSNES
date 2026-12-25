import SwiftUI
import zlib
import MetalKit
import UniformTypeIdentifiers

struct Param: Identifiable { let id: Int; let key, section, label: String; let min, max, def: Float; let options: [String]; let toggle: Bool; let pocket: Int }
struct Look: Identifiable, Hashable { let name, group, pocket, set: String; var id: String { group + name } }

@Observable final class Model {
    let lab = Engine(resources: Bundle.main.resourcePath!)!
    let params: [Param]
    var v: [Float]
    var looks: [Look] = []
    var look: Look?
    var edited = false
    var playing = false
    var message = "" { didSet { let t = message; if playing, !t.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.message == t { self.message = "" } } } } }
    var stats = ""
    var games: [Game] = []
    var loading = true
    var query = ""
    var category = "all"
    var browsing = true { didSet { if playing { hold() }; if browsing { input.release() }; if !browsing { DispatchQueue.main.async { if let g = GameView.now { g.window?.makeFirstResponder(g) } } } } }
    var grid = UserDefaults.standard.object(forKey: "grid") as? Bool ?? true { didSet { UserDefaults.standard.set(grid, forKey: "grid") } }
    var favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? []) { didSet { UserDefaults.standard.set(Array(favorites), forKey: "favorites") } }
    var played = UserDefaults.standard.dictionary(forKey: "played") as? [String: Date] ?? [:] { didSet { UserDefaults.standard.set(played, forKey: "played") } }
    var folders = (UserDefaults.standard.stringArray(forKey: "folders") ?? []).map { URL(fileURLWithPath: $0) } { didSet { UserDefaults.standard.set(folders.map(\.path), forKey: "folders") } }
    var pocket = UserDefaults.standard.bool(forKey: "pocket") { didSet { lab.pocket = pocket; size(); UserDefaults.standard.set(pocket, forKey: "pocket"); if ownLook { saveGame() } } }
    var against = true { didSet { lab.against = against } } // in Pocket mode, compare with the full effects
    var ownLook = false // this game always starts with its own look
    var crc = ""
    var slot = 1
    var compare: Float = 0 { didSet { lab.compare = compare } }
    var volume: Float = 0.8 { didSet { lab.volume = volume; UserDefaults.standard.set(volume, forKey: "volume") } }
    var scale = 0 { didSet { size(); UserDefaults.standard.set(scale, forKey: "scale") } }
    var pocketScale = 4 { didSet { size(); UserDefaults.standard.set(pocketScale, forKey: "pocketScale") } } // Pocket mode has its own picture size
    func size() { lab.scaleMode = Int32(pocket ? pocketScale : scale) }
    var showLooks = UserDefaults.standard.object(forKey: "showLooks") as? Bool ?? true { didSet { UserDefaults.standard.set(showLooks, forKey: "showLooks") } }
    var showSettings = UserDefaults.standard.object(forKey: "showSettings") as? Bool ?? true { didSet { UserDefaults.standard.set(showSettings, forKey: "showSettings") } }
    var folds: [String: Bool] = [:]
    var used: Set<String> = [] // sections the look uses start open
    func isOpen(_ s: String) -> Bool { folds[s] ?? (used.isEmpty ? s == "Smoothing" : used.contains(s)) }
    func uses(_ s: String) -> Bool { params.contains { $0.section == s && v[$0.id] != $0.def } }
    var paused = false { didSet { hold() } }
    var mapping = false { didSet { hold() } } // the Controls window is in front
    func hold() { lab.paused = paused || browsing || mapping }

    init() {
        params = (0..<Int(kParamCount)).map { i in
            let p = neoParam(Int32(i)).pointee; let o = String(cString: p.options)
            return Param(id: i, key: String(cString: p.key), section: String(cString: p.section), label: String(cString: p.label), min: p.min, max: p.max, def: p.def, options: o.contains("|") ? o.components(separatedBy: "|") : [], toggle: o == "toggle", pocket: Int(p.pocket))
        }
        v = params.map(\.def)
        let d = UserDefaults.standard
        volume = d.object(forKey: "volume") as? Float ?? 0.8; lab.volume = volume
        scale = min(2, d.integer(forKey: "scale")); pocketScale = d.object(forKey: "pocketScale") as? Int ?? 4; size()
        readLooks()
        let a = CommandLine.arguments
        if a.count > 1, FileManager.default.fileExists(atPath: a[1]) { DispatchQueue.main.async { self.open(URL(fileURLWithPath: a[1])) } }
        apply(looks.first { $0.id == (a.count > 2 ? a[2] : d.string(forKey: "look")) } ?? looks[0])
        lab.pocket = pocket; lab.against = true; loadLibrary()
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in self.stats = self.playing ? (self.lab.stats() ?? "") : ""; if let e = self.lab.shaderError { self.message = e } }
    }
    func loadLibrary() { let f = folders; loading = true; DispatchQueue.global(qos: .userInitiated).async { let g = readLibrary(f); DispatchQueue.main.async { self.games = g; self.loading = false } } }
    func addFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.message = "Choose a folder with games"; if p.runModal() == .OK, let u = p.url, !folders.contains(u) { folders.append(u); loadLibrary() } }
    func readLooks() {
        let t = (try? String(contentsOfFile: Bundle.main.resourcePath! + "/Looks.txt", encoding: .utf8)) ?? ""
        looks = t.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { l in
            let p = l.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count >= 4, !neoHasFFmpeg(), p[3].range(of: "sm_(bg|fr|sp)=[234]\\b", options: .regularExpression) != nil { return nil }
            return p.count >= 4 ? Look(name: p[0], group: p[1], pocket: p[2], set: p[3]) : nil
        }
        let mine = UserDefaults.standard.dictionary(forKey: "mine") as? [String: String] ?? [:]
        looks += mine.sorted { $0.key < $1.key }.map { Look(name: $0.key, group: "My looks", pocket: "", set: $0.value) }
    }
    func set(_ i: Int, _ x: Float) { v[i] = x; neoSet(Int32(i), x); edited = true; if params[i].section == "This game" || ownLook { saveGame() } }
    func apply(_ l: Look, remember: Bool = true) {
        for p in params where p.section != "This game" { v[p.id] = p.def }
        for s in l.set.split(separator: " ") { let k = s.split(separator: "="); if k.count == 2, let p = params.first(where: { $0.key == k[0] }), let x = Float(k[1]) { v[p.id] = x } }
        for i in v.indices { neoSet(Int32(i), v[i]) }
        used = Set(params.filter { $0.section != "This game" && v[$0.id] != $0.def }.map(\.section)); look = l; edited = false; if remember { UserDefaults.standard.set(l.id, forKey: "look"); if ownLook { saveGame() } }
    }
    func step(_ d: Int) { guard let l = look, let i = looks.firstIndex(of: l) else { return }; apply(looks[(i + d + looks.count) % looks.count]) }
    var text: String { params.filter { $0.section != "This game" && v[$0.id] != $0.def }.map { "\($0.key)=\((v[$0.id] * 100).rounded() / 100)" }.joined(separator: " ") }
    // One small file per game, so the same choices can go into the Pocket core later
    var gameFile: URL { support.appendingPathComponent("Games/\(lab.title ?? "").json") }
    func saveGame() {
        guard playing else { return }
        var o: [String: Any] = ["game": lab.title ?? "", "crc32": crc]; for p in params where p.section == "This game" { if p.toggle { o[p.key] = v[p.id] > 0.5 } else { o[p.key] = p.options[Int(v[p.id])] } }
        if ownLook { o["look"] = look?.name ?? ""; o["settings"] = text; o["pocket"] = pocket }
        try? FileManager.default.createDirectory(at: gameFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: gameFile) } catch { message = error.localizedDescription }
    }
    func readGame() {
        guard let d = try? Data(contentsOf: gameFile), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        for p in params where p.section == "This game" { if let b = o[p.key] as? Bool, p.toggle { v[p.id] = b ? 1 : 0 } else if let t = o[p.key] as? String, let i = p.options.firstIndex(of: t) { v[p.id] = Float(i) }; neoSet(Int32(p.id), v[p.id]) }
        if let t = o["settings"] as? String, let n = o["look"] as? String { pocket = o["pocket"] as? Bool ?? pocket; apply(looks.first { $0.name == n && $0.set == t } ?? Look(name: n, group: "This game", pocket: "", set: t), remember: false); ownLook = true }
    }
    func keepPicture() { // the last scene stands in for a missing cover
        guard playing, let n = lab.title, let d = lab.png(true), d.count > 3000 else { return }
        let u = support.appendingPathComponent("Pictures/\(plain(String(n.prefix { $0 != "(" && $0 != "[" }))).png"); try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: u)
    }
    func open(_ u: URL) {
        if playing { // the core holds one game per process
            let c = NSWorkspace.OpenConfiguration(); c.createsNewApplicationInstance = true; c.arguments = [u.path, UserDefaults.standard.string(forKey: "look") ?? ""]; if let h = ProcessInfo.processInfo.environment["NEO_HOME"] { c.environment = ["NEO_HOME": h] }
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
            return
        }
        if let e = lab.open(u.path) { message = u.lastPathComponent.hasPrefix("BS ") ? "This Satellaview game needs a BIOS file, which NeoSNES can't use yet." : e; return }
        if let d = try? Data(contentsOf: u) { crc = String(format: "%08x", d.dropFirst(d.count % 1024 == 512 ? 512 : 0).withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) }) }
        playing = true; browsing = false; readGame(); played[u.deletingPathExtension().lastPathComponent] = Date()
        NSDocumentController.shared.noteNewRecentDocumentURL(u); message = ""; delegate.window?.title = lab.title
    }
    func choose() { let p = NSOpenPanel(); p.allowedContentTypes = ["smc", "sfc"].compactMap { UTType(filenameExtension: $0) }; if p.runModal() == .OK, let u = p.url { open(u) } }
    func saveLook() {
        let a = NSAlert(); a.messageText = "Name this look"; let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24)); a.accessoryView = f; a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty else { return }
        var m = UserDefaults.standard.dictionary(forKey: "mine") as? [String: String] ?? [:]; m[f.stringValue] = text; UserDefaults.standard.set(m, forKey: "mine"); readLooks()
        if let l = looks.first(where: { $0.group == "My looks" && $0.name == f.stringValue }) { apply(l) }
    }
    func screenshot() {
        guard let d = lab.png(false) else { return }
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/\(lab.title ?? "SNES") - \(look?.name ?? "") \(Int(Date().timeIntervalSince1970)).png")
        do { try d.write(to: u); message = "Picture saved to the Desktop" } catch { message = error.localizedDescription }
    }
}
let model = Model()
let input = Input(store: .standard)
let testing = ProcessInfo.processInfo.environment["NEO_SHOT"] != nil

func act(_ j: Int, _ down: Bool) {
    if j < 12 { model.lab.button(Int32(j), down: down); return }
    switch jobs[j].key {
    case "fast": model.lab.fast = down
    case "original": model.lab.compare = down ? 1 : model.compare
    case _ where !down: break
    case "pause": model.paused.toggle()
    case "frame": model.paused = true; model.lab.stepOne = true
    case "previous": model.step(-1)
    case "next": model.step(1)
    case "split": model.compare = model.compare > 0 ? 0 : 0.5
    case "pocket": model.pocket.toggle()
    case "save": delegate.saveState()
    case "load": delegate.loadState()
    default: break
    }
}
func keyHint(_ k: String) -> String { let l = input.map.inputs(jobs.firstIndex { $0.key == k }!, 0); return l.isEmpty ? "" : " (" + l.map(keyName).joined(separator: ", ") + ")" }

final class GameView: MTKView {
    static weak var now: GameView?
    var area: NSTrackingArea?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) { if e.modifierFlags.contains(.command) { super.keyDown(with: e) } else { input.key(e.keyCode, true, again: e.isARepeat) } }
    override func keyUp(with e: NSEvent) { input.key(e.keyCode, false) }
    override func flagsChanged(with e: NSEvent) { input.flags(e.keyCode, e.modifierFlags.rawValue) }
    override func resignFirstResponder() -> Bool { input.release(); return true }
    override func updateTrackingAreas() { if let a = area { removeTrackingArea(a) }; area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(area!) }
    func track(_ e: NSEvent) { let p = convert(e.locationInWindow, from: nil); model.lab.mouse = CGPoint(x: p.x / bounds.width, y: 1 - p.y / bounds.height) }
    override func mouseMoved(with e: NSEvent) { track(e) }
    override func mouseDragged(with e: NSEvent) { track(e); if model.compare > 0 { model.compare = Float(min(0.99, max(0.01, model.lab.mouse.x))) } }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); track(e); if model.compare == 0 { model.lab.heroAtMouse() } }
}
struct Screen: NSViewRepresentable {
    func makeNSView(context: Context) -> GameView {
        let v = GameView(frame: .zero, device: MTLCreateSystemDefaultDevice()); v.colorPixelFormat = .bgra8Unorm; v.colorspace = CGColorSpace(name: CGColorSpace.sRGB); v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1); v.preferredFramesPerSecond = 120; v.delegate = model.lab; GameView.now = v
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ v: GameView, context: Context) {}
}

// ---------------------------------------------------------------- window
let edge: CGFloat = 16 // the one margin used everywhere
struct Setting: View {
    let p: Param; @Bindable var m = model
    static let help = ["gi": "Bright things light the scene. Walls and characters block the light", "steps": "Light in chunky bands instead of a smooth fade", "keep": "Brings back small details such as eyes and sparkles", "rush": "Blurs the far scenery during fast moves", "ao": "A soft shade where things touch the ground", "lantern": "Every character gives off a little light", "relief": "Gives flat surfaces depth under light", "lsize": "Larger scanlines and stripes, easier to see on a small screen", "stripe": "The colored stripes or dots of the tube. Auto shows them, except in Pocket mode", "gain": "In Pocket mode there are two steps: normal, and half again as bright from 125%"]
    var x: Float { m.v[p.id] }
    var off: Bool { m.pocket && p.pocket == 2 }
    var value: String {
        switch p.key {
        case "hour": let t = Int(x * 60 + 0.5); return String(format: "%d:%02d", t / 60 % 24, t % 60)
        case "steps": return x < 0.5 ? "Off" : "\(Int(x + 0.5))"
        case "torchr": return "\(Int(x))"
        default: return "\(Int((x * 100).rounded()))%"
        }
    }
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) { Text(p.label).lineLimit(1); if m.pocket, p.section != "This game" { Image(systemName: ["checkmark.seal.fill", "questionmark.circle", "nosign"][p.pocket]).font(.caption2).foregroundStyle(p.pocket == 0 ? .green : .secondary) } }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(x == p.def ? .secondary : .primary)
            if p.toggle { Toggle("", isOn: Binding(get: { x > 0.5 }, set: { m.set(p.id, $0 ? 1 : 0) })).toggleStyle(.switch).labelsHidden() }
            else if !p.options.isEmpty { Picker("", selection: Binding(get: { Int(x + 0.5) }, set: { m.set(p.id, Float($0)) })) { ForEach(p.options.indices.filter { neoHasFFmpeg() || p.section != "Smoothing" || !(2...4).contains($0) }, id: \.self) { Text(p.options[$0]).tag($0).selectionDisabled(m.pocket && (p.section == "Smoothing" && $0 > 1 || p.key == "scr" && $0 > 3)) } }.labelsHidden().frame(width: 152, alignment: .trailing) }
            else {
                Slider(value: Binding(get: { x }, set: { m.set(p.id, $0) }), in: p.min...p.max).frame(width: 108)
                Text(value).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
            }
        }.disabled(off).opacity(off ? 0.4 : 1).controlSize(.small).frame(height: 26).contentShape(Rectangle()).onTapGesture(count: 2) { m.set(p.id, p.def) }
            .help((Self.help[p.key].map { $0 + ". " } ?? "") + (m.pocket ? ["Already built into a Pocket core. ", "Should be possible on the Pocket. An estimate, not built yet. ", "Not possible on the Pocket as designed. "][p.pocket] : "") + "Double-click to reset")
    }
}
struct OwnLook: View {
    @Bindable var m = model
    var body: some View {
        HStack { Text("Always use this look"); Spacer(); Toggle("", isOn: Binding(get: { m.ownLook }, set: { m.ownLook = $0; m.saveGame() })).toggleStyle(.switch).labelsHidden() }.controlSize(.small).frame(height: 26).disabled(!m.playing).help("Start this game with the current look and settings every time")
        HStack { Spacer(); Button("Show File") { m.saveGame(); NSWorkspace.shared.activateFileViewerSelecting([m.gameFile]) } }.controlSize(.small).frame(height: 26).disabled(!m.playing).help("These choices are kept in one small file per game")
    }
}
struct Controls: View {
    @Bindable var m = model
    var sections: [String] { m.params.reduce(into: []) { if !$0.contains($1.section) { $0.append($1.section) } } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(m.look?.name ?? "").font(.headline).lineLimit(1); if m.edited { Text("Changed").font(.caption).foregroundStyle(.orange) } }
                if m.pocket { let n = m.params.filter { ($0.pocket == 2 || ($0.key == "scr" && m.v[$0.id] > 3.5)) && $0.key != "keep" && m.v[$0.id] != $0.def }.count + (m.v[0...2].contains { $0 > 1.5 } ? 1 : 0); Text(n == 0 ? "Pocket mode: everything in this look could work, by today's estimate." : "Pocket mode: \(n) effect\(n == 1 ? "" : "s") of this look left out or simplified.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                else if let t = m.look?.pocket, !t.isEmpty { Text("On the Pocket: " + t).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 8) {
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString((m.look?.name ?? "") + ": " + m.text, forType: .string); m.message = "Settings copied as text" }.help("Copy these settings as text")
                    Button("Save As…") { m.saveLook() }.help("Keep these settings as your own look")
                    Button("Reset") { if let l = m.look { m.apply(l) } }.disabled(!m.edited).help("Back to how this look started")
                }.controlSize(.small).padding(.top, 4)
            }.padding(edge)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.self) { s in
                        let open = m.isOpen(s)
                        Button { m.folds[s] = !open } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").font(.caption2.bold()).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.secondary).frame(width: 10)
                                Text(s).fontWeight(.semibold); Spacer()
                                if m.uses(s) { Circle().fill(Color.accentColor).frame(width: 6, height: 6).help("In use") }
                            }.frame(height: 34).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if open { VStack(spacing: 2) { ForEach(m.params.filter { $0.section == s }) { Setting(p: $0) }; if s == "This game" { OwnLook() } }.padding(.leading, edge).padding(.bottom, 10) }
                        Divider()
                    }
                }.padding(.horizontal, edge)
            }
        }.frame(width: 330).background(Color(nsColor: .windowBackgroundColor))
    }
}
struct Row: View {
    let title: String; var icon = "", count = -1; let on: Bool, act: () -> Void
    @State var over = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 7) { if !icon.isEmpty { Image(systemName: icon).frame(width: 16).foregroundStyle(on ? Color.white : .secondary) }; Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading); if count >= 0 { Text("\(count)").font(.caption).monospacedDigit().foregroundStyle(on ? Color.white.opacity(0.8) : .secondary) } }.padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : over ? Color.primary.opacity(0.08) : .clear)).foregroundStyle(on ? Color.white : .primary).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}
struct Looks: View {
    @Bindable var m = model
    var groups: [String] { m.looks.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }
    var body: some View {
        ScrollViewReader { r in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(groups, id: \.self) { g in
                        Text(g).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, g == groups.first ? 0 : 14).padding(.bottom, 4)
                        ForEach(m.looks.filter { $0.group == g }) { l in Row(title: l.name, on: l == m.look) { m.apply(l) }.id(l.id) }
                    }
                }.padding(.horizontal, edge - 8).padding(.vertical, edge)
            }.onChange(of: m.look) { if let l = m.look { r.scrollTo(l.id) } }.onAppear { DispatchQueue.main.async { if let l = m.look { r.scrollTo(l.id, anchor: .center) } } }
        }.frame(width: 232).background(Color(nsColor: .windowBackgroundColor))
    }
}
struct Bar: View {
    @Bindable var m = model
    var body: some View {
        let z = m.stats.components(separatedBy: "   ")
        HStack(spacing: 14) {
            if m.pocket { Text("Pocket mode").foregroundStyle(.green) }
            if m.playing { Text(z[0]).monospacedDigit().help(m.stats); if z.count > 3 { Text(z[3...].joined(separator: ", ")) } }
            Spacer(minLength: 12); if m.playing { Text(m.message).lineLimit(1) }; Spacer(minLength: 12)
            if m.compare > 0, m.pocket { Picker("", selection: $m.against) { Text("Left: Original").tag(false); Text("Left: Full Effects").tag(true) }.labelsHidden().frame(width: 138).help("What the left side shows") }
            Picker("", selection: m.pocket ? $m.pocketScale : $m.scale) { if m.pocket { Text("Real Size").tag(4); Text("Pixel for Pixel").tag(3); Divider() }; Text("Fill").tag(0); Text("Whole Steps").tag(1); Text("Square Pixels").tag(2) }.labelsHidden().frame(width: 124).help(m.pocket ? "Real Size shows the Pocket as large as it is in your hand" : "Picture size")
            HStack(spacing: 6) { Image(systemName: m.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18); Slider(value: $m.volume, in: 0...1).frame(width: 84) }.help("Volume")
        }.font(.caption).controlSize(.small).foregroundStyle(.secondary).padding(.horizontal, edge).frame(height: 34).background(Color(nsColor: .windowBackgroundColor))
    }
}
struct Main: View {
    @Bindable var m = model
    var body: some View {
        HStack(spacing: 0) {
            if m.showLooks { if m.browsing { Categories() } else { Looks() }; Divider() }
            VStack(spacing: 0) { ZStack { if m.playing { Screen().opacity(m.browsing ? 0 : 1) }; if m.browsing { Library() } }; if !m.browsing { Divider(); Bar() } }.frame(minWidth: 480)
            if m.showSettings, !m.browsing { Divider(); Controls() }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { Button { m.showLooks.toggle() } label: { Label("Sidebar", systemImage: "sidebar.left") }.help("Show or hide the sidebar (⌃⌘S)") }
            ToolbarItem(placement: .navigation) { Button { m.browsing.toggle() } label: { Label("Games", systemImage: m.browsing && m.playing ? "chevron.left" : "square.grid.2x2") }.help(m.browsing ? "Back to the game (⇧⌘L)" : "Choose another game (⇧⌘L)").disabled(!m.playing) }
            ToolbarItem(placement: .primaryAction) { Button { delegate.controls() } label: { Label("Controls", systemImage: "gamecontroller") }.help("Keys and controller (⌘,)") }
            if !m.browsing {
                ToolbarItem(placement: .primaryAction) { Toggle(isOn: $m.pocket) { Label("Pocket Mode", systemImage: "rectangle.portrait.and.arrow.right").labelStyle(.titleOnly) }.toggleStyle(.button).help("Show only what the Analogue Pocket core could do" + keyHint("pocket")) }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { m.paused.toggle() } label: { Label(m.paused ? "Play" : "Pause", systemImage: m.paused ? "play.fill" : "pause.fill") }.help("Pause" + keyHint("pause"))
                    Button { m.compare = m.compare > 0 ? 0 : 0.5 } label: { Label("Compare", systemImage: m.compare > 0 ? "rectangle.lefthalf.filled" : "rectangle.split.2x1") }.help("Split the picture\(keyHint("split")). Drag to move it")
                    Button { m.screenshot() } label: { Label("Picture", systemImage: "camera") }.help("Save a picture to the Desktop")
                }
                if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
                ToolbarItem(placement: .primaryAction) { Button { m.showSettings.toggle() } label: { Label("Settings", systemImage: "sidebar.right") }.help("Show or hide the settings (⌥⌘I)") }
            }
        }.preferredColorScheme(.dark)
    }
}
final class Delegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var window: NSWindow!, buttons: ButtonsWindow?
    let slots = NSMenu(title: "State Slot")
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(testing ? .accessory : .regular); menus()
        let c = NSHostingController(rootView: Main().frame(minHeight: 560)); c.sizingOptions = [.minSize]; c.sceneBridgingOptions = [.toolbars]
        window = NSWindow(contentViewController: c); window.styleMask = [.titled, .closable, .miniaturizable, .resizable]; window.toolbarStyle = .unified; window.isRestorable = false; window.title = model.playing ? model.lab.title : "NeoSNES"
        window.setContentSize(NSSize(width: 1380, height: 820)); window.center(); window.setFrameAutosaveName("main")
        if testing { window.orderBack(nil) } // a check never takes the keyboard
        else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        input.send = act; input.live = { model.playing && !model.browsing && !model.mapping && (self.window.isKeyWindow || testing) }; input.watch()
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in input.release() }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in self.buttons?.close() }
        // for checking the window without a person: a picture of it, then quit
        for k in (ProcessInfo.processInfo.environment["NEO_KEYS"] ?? "").split(separator: ",") { // key@second:length, for the same check
            let z = k.split(whereSeparator: { "@:".contains($0) }).compactMap { Double($0) }
            for (t, d) in [(NSEvent.EventType.keyDown, 0.0), (.keyUp, z[2])] { DispatchQueue.main.asyncAfter(deadline: .now() + z[1] + d) { let bit: UInt = [56: 0x20002, 60: 0x20004, 59: 0x40001, 62: 0x42000, 58: 0x80020, 61: 0x80040][Int(z[0])] ?? 0, w: NSWindow = self.buttons?.isVisible == true ? self.buttons! : self.window; if let e = NSEvent.keyEvent(with: bit != 0 ? .flagsChanged : t, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: d == 0 ? bit : 0), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(z[0])) { w.sendEvent(e) } } }
        }
        for k in (ProcessInfo.processInfo.environment["NEO_STEPS"] ?? "").split(separator: ",") { // second:step=value, inside this app only
            let z = k.split(separator: ":", maxSplits: 1), w = z[1].split(separator: "=", maxSplits: 1).map(String.init), x = w.count > 1 ? w[1] : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(z[0]) ?? 0)) { switch w[0] { case "find": model.query = x; case "category": model.query = ""; model.category = x; case "grid": model.grid = x == "1"; case "play": if let g = model.shown.first { model.open(g.best.url) }; case "pocket": model.pocket = x == "1"; case "split": model.compare = Float(x) ?? 0; case "games": model.browsing = x == "1"; case "looks": model.showLooks = x == "1"; case "settings": model.showSettings = x == "1"; case "size": if model.pocket { model.pocketScale = Int(x) ?? 0 } else { model.scale = Int(x) ?? 0 }; case "look": if let l = model.looks.first(where: { $0.name == x }) { model.apply(l) }; case "own": model.ownLook = x == "1"; model.saveGame(); case "fold": model.folds[x] = true; case "state": _ = model.lab.readState(x)
                case "controls": if x == "0" { self.buttons?.close() } else { self.controls(); input.device = x == "controller" ? 1 : 0 }
                case "pad": let s = Set(x.split(separator: "+").map(String.init)); if input.pretend == nil { input.pretend = "Test Controller" }; input.pads(ObjectIdentifier(self), s) // press these on a controller that is not there
                case "job": if let j = jobs.firstIndex(where: { $0.key == x }) { input.start(j) }
                case "dark": NSApp.appearance = NSAppearance(named: x == "1" ? .darkAqua : .aqua); default: break } }
        }
        if let p = ProcessInfo.processInfo.environment["NEO_SHOT"] { DispatchQueue.main.asyncAfter(deadline: .now() + (Double(ProcessInfo.processInfo.environment["NEO_WAIT"] ?? "6") ?? 6)) { print(model.stats, model.message, model.lab.soundReport() ?? "", "focus", self.window.firstResponder is GameView); for w in NSApp.windows { print(w.windowNumber, type(of: w), w.frame, w.isVisible, w.occlusionState.contains(.visible), w.screen?.frame ?? .zero) }; if let w = self.buttons?.isVisible == true ? self.buttons : NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let c = w.contentView?.superview, let r = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: p)) }; try? model.lab.png(false)?.write(to: URL(fileURLWithPath: p + ".game.png")); if let n = ProcessInfo.processInfo.environment["NEO_NEXT"] { model.open(URL(fileURLWithPath: n)) } else { NSApp.terminate(nil) } } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func item(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String, shift: Bool = false) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: k); if shift { i.keyEquivalentModifierMask = [.command, .shift] } }
    func menus() {
        let bar = NSMenu()
        func menu(_ t: String) -> NSMenu { let i = bar.addItem(withTitle: t, action: nil, keyEquivalent: ""); let m = NSMenu(title: t); i.submenu = m; return m }
        let n = menu("NeoSNES"); item(n, "Settings…", #selector(controls), ","); n.addItem(.separator()); item(n, "Quit NeoSNES", #selector(NSApplication.terminate(_:)), "q")
        let f = menu("File"); item(f, "Open Game…", #selector(openGame), "o"); item(f, "Games", #selector(library), "l", shift: true); item(f, "Close", #selector(NSWindow.performClose(_:)), "w")
        let e = menu("Edit"); item(e, "Copy", #selector(NSText.copy(_:)), "c"); item(e, "Paste", #selector(NSText.paste(_:)), "v"); item(e, "Select All", #selector(NSText.selectAll(_:)), "a")
        let g = menu("Game"); item(g, "Save State", #selector(saveState), "s"); item(g, "Load State", #selector(loadState), "l"); g.addItem(.separator())
        for i in 1...5 { let x = slots.addItem(withTitle: "Slot \(i)", action: #selector(slot(_:)), keyEquivalent: "\(i)"); x.tag = i; x.state = i == 1 ? .on : .off }
        g.addItem(withTitle: "State Slot", action: nil, keyEquivalent: "").submenu = slots
        item(g, "Reset", #selector(reset), "r"); g.addItem(.separator()); item(g, "Reload Shaders and Looks", #selector(reload), "r", shift: true)
        let v = menu("View"); v.addItem(withTitle: "Sidebar", action: #selector(looksPanel), keyEquivalent: "s").keyEquivalentModifierMask = [.command, .control]; v.addItem(withTitle: "Settings Panel", action: #selector(settingsPanel), keyEquivalent: "i").keyEquivalentModifierMask = [.command, .option]; item(v, "Pocket Mode", #selector(pocketMode), "p", shift: true); v.addItem(.separator()); let x = v.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); x.keyEquivalentModifierMask = [.command, .control]
        NSApp.mainMenu = bar
    }
    @objc func controls() {
        if buttons == nil { buttons = ButtonsWindow(input) { model.mapping = $0 } }
        input.release(); model.mapping = true; if testing { buttons!.orderBack(nil) } else { buttons!.makeKeyAndOrderFront(nil) }
    }
    @objc func openGame() { model.choose() }
    @objc func library() { if model.playing { model.browsing.toggle() } }
    @objc func pocketMode() { model.pocket.toggle() }
    @objc func saveState() { model.lab.saveState(Int32(model.slot)); model.message = model.lab.status }
    @objc func loadState() { model.message = model.lab.loadState(Int32(model.slot)) ? model.lab.status : "Slot \(model.slot) is empty" }
    @objc func slot(_ i: NSMenuItem) { model.slot = i.tag; for x in slots.items { x.state = x == i ? .on : .off } }
    @objc func looksPanel() { model.showLooks.toggle() }
    @objc func settingsPanel() { model.showSettings.toggle() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { if i.action == #selector(looksPanel) { i.state = model.showLooks ? .on : .off }; if i.action == #selector(pocketMode) { i.state = model.pocket ? .on : .off }; if i.action == #selector(settingsPanel) { i.state = model.showSettings ? .on : .off }; return true }
    @objc func reset() { model.lab.reset() }
    @objc func reload() { model.message = ""; if model.lab.loadShaders() { model.readLooks(); if let l = model.looks.first(where: { $0.id == model.look?.id }) { model.apply(l) }; model.message = "Reloaded" } }
    func applicationWillTerminate(_ n: Notification) { model.keepPicture(); model.lab.close() }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.run()
