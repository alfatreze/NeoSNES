import Foundation
import Observation
import GameController
import Carbon.HIToolbox

// Everything a key or a controller button can do. The first twelve are the SNES buttons, in the order Engine wants
let jobs: [(key: String, name: String)] = [("up", "Up"), ("down", "Down"), ("left", "Left"), ("right", "Right"), ("a", "A"), ("b", "B"), ("x", "X"), ("y", "Y"), ("l", "L"), ("r", "R"), ("start", "Start"), ("select", "Select"),
    ("pause", "Pause"), ("fast", "Fast, While Held"), ("frame", "Next Frame"), ("original", "Original, While Held"), ("previous", "Previous Look"), ("next", "Next Look"), ("split", "Split View"), ("pocket", "Pocket Mode"), ("save", "Save State"), ("load", "Load State"), ("combo", "Combo Button")]
let comboJob = 22, frameJob = 14

// Controller inputs are named by where they are. "+east" means east while the combo button is held
let padInputs: [(id: String, element: String, name: String, symbol: String)] = [
    ("up", "", "D-pad Up", "dpad.up.filled"), ("down", "", "D-pad Down", "dpad.down.filled"), ("left", "", "D-pad Left", "dpad.left.filled"), ("right", "", "D-pad Right", "dpad.right.filled"),
    ("south", GCInputButtonA, "Bottom Button", "circle.grid.cross.down.filled"), ("east", GCInputButtonB, "Right Button", "circle.grid.cross.right.filled"), ("west", GCInputButtonX, "Left Button", "circle.grid.cross.left.filled"), ("north", GCInputButtonY, "Top Button", "circle.grid.cross.up.filled"),
    ("l1", GCInputLeftShoulder, "Left Shoulder", "l1.button.roundedbottom.horizontal"), ("r1", GCInputRightShoulder, "Right Shoulder", "r1.button.roundedbottom.horizontal"), ("l2", GCInputLeftTrigger, "Left Trigger", "l2.button.roundedtop.horizontal"), ("r2", GCInputRightTrigger, "Right Trigger", "r2.button.roundedtop.horizontal"),
    ("menu", GCInputButtonMenu, "Menu Button", "line.3.horizontal.circle"), ("options", GCInputButtonOptions, "Options Button", "ellipsis.circle"), ("home", GCInputButtonHome, "Home Button", "house.circle"), ("share", GCInputButtonShare, "Share Button", "square.and.arrow.up.circle"),
    ("l3", GCInputLeftThumbstickButton, "Left Stick Press", "l.joystick.press.down"), ("r3", GCInputRightThumbstickButton, "Right Stick Press", "r.joystick.press.down"),
    ("rup", "", "Right Stick Up", "r.joystick.tilt.up"), ("rdown", "", "Right Stick Down", "r.joystick.tilt.down"), ("rleft", "", "Right Stick Left", "r.joystick.tilt.left"), ("rright", "", "Right Stick Right", "r.joystick.tilt.right"),
    ("paddle1", GCInputXboxPaddleOne, "Paddle 1", "1.circle"), ("paddle2", GCInputXboxPaddleTwo, "Paddle 2", "2.circle"), ("paddle3", GCInputXboxPaddleThree, "Paddle 3", "3.circle"), ("paddle4", GCInputXboxPaddleFour, "Paddle 4", "4.circle"), ("touchpad", GCInputDualShockTouchpadButton, "Touchpad Button", "rectangle.and.hand.point.up.left")]

// ---------------------------------------------------------------- the choices, kept under one key in UserDefaults
struct Mapping: Equatable {
    static let devices = ["keyboard", "controller"]
    var sets: [[String: Int]] = [ // key code or controller input: job. One input never does two things
        ["126": 0, "125": 1, "123": 2, "124": 3, "7": 4, "6": 5, "1": 6, "0": 7, "12": 8, "13": 9, "36": 10, "56": 11, "60": 11, "49": 12, "48": 13, "47": 14, "8": 15, "33": 16, "30": 17, "44": 18, "35": 19],
        ["up": 0, "down": 1, "left": 2, "right": 3, "east": 4, "south": 5, "north": 6, "west": 7, "l1": 8, "r1": 9, "menu": 10, "options": 11, "+east": 12, "r2": 13, "+south": 14, "r3": 15, "+left": 16, "+right": 17, "+up": 18, "+down": 19, "+r1": 20, "+l1": 21, "l2": 22]]
    var byLabel = false, stick = true

    init() {}
    // A job that is missing or makes no sense gets its default back, unless that input is taken by now
    init(saved: Any?) {
        guard let o = saved as? [String: Any] else { return }
        byLabel = o["matchLabels"] as? Bool ?? byLabel; stick = o["stickIsDpad"] as? Bool ?? stick
        for d in 0...1 {
            guard let t = o[Self.devices[d]] as? [String: Any] else { continue }
            let given = jobs.indices.map { j -> [String]? in guard let l = t[jobs[j].key] as? [String] else { return nil }; let g = l.filter { Self.usable($0, d) && !(j == comboJob && $0.hasPrefix("+")) }; return g.isEmpty && !l.isEmpty ? nil : g }
            var s: [String: Int] = [:]
            for j in jobs.indices { for i in given[j] ?? [] where s[i] == nil { s[i] = j } }
            for (i, j) in sets[d] where given[j] == nil && s[i] == nil { s[i] = j }
            sets[d] = s
        }
    }
    var saved: [String: Any] {
        var o: [String: Any] = ["matchLabels": byLabel, "stickIsDpad": stick]
        for d in 0...1 { o[Self.devices[d]] = Dictionary(uniqueKeysWithValues: jobs.indices.filter { d == 1 || $0 != comboJob }.map { (jobs[$0].key, inputs($0, d)) }) }
        return o
    }
    // Escape cancels, Command belongs to the menus, and Caps Lock and Fn never say when they are let go
    static func usable(_ i: String, _ d: Int) -> Bool { d == 0 ? UInt16(i).map { $0 < 128 && ![53, 54, 55, 57, 63].contains($0) } ?? false : padInputs.contains { i == $0.id || i == "+" + $0.id } }
    func inputs(_ j: Int, _ d: Int) -> [String] { sets[d].filter { $0.value == j }.keys.sorted() }
    mutating func clear(_ j: Int, _ d: Int) { sets[d] = sets[d].filter { $0.value != j } }
    // Returns the job that had this input before. It gets the old input in exchange, so nothing is left without one
    mutating func assign(_ i: String, to j: Int, _ d: Int) -> Int? {
        let old = inputs(j, d), loser = sets[d][i]
        clear(j, d); sets[d][i] = j
        guard let l = loser, l != j else { return nil }
        if inputs(l, d).isEmpty { for o in old where !(l == comboJob && o.hasPrefix("+")) { sets[d][o] = l } }
        return l
    }
}

// Pressed past half way, let go a little before that, so a resting thumb does not flicker
func pushed(_ v: Float, _ was: Bool) -> Bool { v > (was ? 0.4 : 0.5) }
func padState(_ v: [String: Float], was: Set<String>, stick: Bool, swap: Bool) -> Set<String> {
    let twin = ["south": "east", "east": "south", "west": "north", "north": "west"]
    let tilt: [(String, String, Float)] = [("up", "ly", 1), ("down", "ly", -1), ("left", "lx", -1), ("right", "lx", 1), ("rup", "ry", 1), ("rdown", "ry", -1), ("rleft", "rx", -1), ("rright", "rx", 1)]
    var s = Set<String>()
    for p in padInputs { let i = swap ? twin[p.id] ?? p.id : p.id; if pushed(v[p.id] ?? 0, was.contains(i)) { s.insert(i) } }
    for (i, a, k) in tilt where (stick || a.hasPrefix("r")) && pushed((v[a] ?? 0) * k, was.contains(i)) { s.insert(i) }
    return s
}
// Left and right are separate keys, but both raise the same flag. The low bits tell which one it is
func modifierDown(_ code: UInt16, _ flags: UInt) -> Bool {
    let bits: [UInt16: (own: UInt, pair: UInt, any: UInt)] = [56: (0x2, 0x6, 0x20000), 60: (0x4, 0x6, 0x20000), 59: (0x1, 0x2001, 0x40000), 62: (0x2000, 0x2001, 0x40000), 58: (0x20, 0x60, 0x80000), 61: (0x40, 0x60, 0x80000)]
    guard let b = bits[code], flags & b.any != 0 else { return false }
    return flags & b.pair == 0 || flags & b.own != 0
}
func keyName(_ code: String) -> String {
    let names = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 56: "Left Shift", 60: "Right Shift", 59: "Left Control", 62: "Right Control", 58: "Left Option", 61: "Right Option", 76: "Enter", 71: "Clear", 114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down", 123: "←", 124: "→", 125: "↓", 126: "↑",
                 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15"]
    guard let c = Int(code) else { return code }; if let n = names[c] { return n }
    guard let s = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(c)" }
    let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data; var dead: UInt32 = 0, n = 0, u = [UniChar](repeating: 0, count: 4)
    d.withUnsafeBytes { _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(c), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &u) }
    let t = String(utf16CodeUnits: u, count: n).uppercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    return t.isEmpty ? "Key \(c)" : (65...92).contains(c) ? "Keypad " + t : t
}

// ---------------------------------------------------------------- what is held now, and the controllers
@Observable final class Input {
    var map: Mapping { didSet { if map != oldValue { store?.set(map.saved, forKey: "input"); gestures() } } }
    private(set) var held: [String: Int] = [:] // device and input: job, or -1 for none
    private(set) var pad: GCController?
    private(set) var catching: Int? // the job waiting for a key or button
    private(set) var note = ""
    private(set) var before: Mapping? // for Undo
    var device = 0 { didSet { stop(); note = "" } } // what the Controls window shows
    var pretend: String? // a controller that is not there, for checking the window
    @ObservationIgnored var live: () -> Bool = { true }  // whether the game should hear it
    @ObservationIgnored var send: (Int, Bool) -> Void = { _, _ in }
    @ObservationIgnored let store: UserDefaults?
    @ObservationIgnored private var states: [ObjectIdentifier: Set<String>] = [:]
    @ObservationIgnored private var active: ObjectIdentifier?
    @ObservationIgnored private var alone: String? // the combo button, pressed with nothing else yet
    @ObservationIgnored private var rest: [Int] = []

    init(store: UserDefaults?) { self.store = store; map = Mapping(saved: store?.object(forKey: "input")) }

    func change(_ i: String, _ down: Bool, _ d: Int) {
        let id = "\(d)\(i)"
        if !down {
            guard let j = held.removeValue(forKey: id) else { return }
            if alone == i, d == 1 { alone = nil; if catching != nil { take(i) } } // the combo button by itself
            if j >= 0, !held.values.contains(j) { send(j, false) }
            return
        }
        guard held[id] == nil else { return }
        if let j = catching {
            held[id] = -1
            guard d == device, Mapping.usable(i, d) else { return }
            if d == 1, j != comboJob, map.sets[1][i] == comboJob { alone = i; return }
            take(alone != nil && j != comboJob ? "+" + i : i); return
        }
        let combo = d == 1 && held.contains { $0.key.hasPrefix("1") && $0.value == comboJob }
        let j = (combo ? map.sets[1]["+" + i] : nil) ?? map.sets[d][i] ?? -1, first = !held.values.contains(j)
        held[id] = j
        if j >= 0, first, live() { send(j, true) }
    }
    func release(_ d: Int? = nil) {
        let gone = held.filter { d == nil || $0.key.hasPrefix("\(d!)") }
        held = held.filter { gone[$0.key] == nil }; alone = nil
        for j in Set(gone.values) where j >= 0 && !held.values.contains(j) { send(j, false) }
    }

    // mapping
    func start(_ j: Int) { release(); catching = catching == j ? nil : j; rest = []; note = ""; gestures() }
    func startAll() { release(); rest = [0, 1, 2, 3, 5, 4, 7, 6, 8, 9, 11, 10]; catching = rest.removeFirst(); note = ""; gestures() }
    func stop() { catching = nil; rest = []; alone = nil; gestures() }
    func clear(_ j: Int) { stop(); before = map; map.clear(j, device); note = "\(jobs[j].name) is not set now." }
    func reset() { stop(); before = map; var m = Mapping(); m.sets[1 - device] = map.sets[1 - device]; if device == 0 { m.byLabel = map.byLabel; m.stick = map.stick }; map = m; note = "Back to the defaults." }
    func undo() { if let b = before { stop(); map = b; before = nil; note = "" } }
    private func take(_ i: String) {
        guard let j = catching else { return }
        var m = map; let l = m.assign(i, to: j, device); alone = nil
        if m != map { before = map }
        map = m; note = l.map { let n = m.inputs($0, device).map(name).joined(separator: " or "); return "\(name(i)) was \(jobs[$0].name), which " + (n.isEmpty ? "is not set now." : "now has \(n).") } ?? ""
        catching = rest.isEmpty ? nil : rest.removeFirst(); if catching == nil { gestures() }
    }

    // keyboard
    func key(_ code: UInt16, _ down: Bool, again: Bool = false) {
        if again { if held["0\(code)"] == frameJob, live() { send(frameJob, true) }; return }
        change("\(code)", down, 0)
    }
    func flags(_ code: UInt16, _ f: UInt) {
        if f & 0x100000 != 0 { release(0); return } // macOS does not report keys let go while Command is held
        for c in [56, 60, 59, 62, 58, 61] as [UInt16] where held["0\(c)"] != nil && !modifierDown(c, f) { change("\(c)", false, 0) }
        if modifierDown(code, f) { change("\(code)", true, 0) }
    }

    // controllers
    func watch() {
        let n = NotificationCenter.default
        n.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] in if let c = $0.object as? GCController { self?.add(c) } }
        n.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] in
            guard let self, let c = $0.object as? GCController else { return }
            self.gone(ObjectIdentifier(c)); if self.pad === c { self.pad = GCController.controllers().first { $0 !== c && $0.extendedGamepad != nil } }
        }
        GCController.controllers().forEach(add)
    }
    private func add(_ c: GCController) {
        guard c.extendedGamepad != nil else { return }
        c.physicalInputProfile.valueDidChangeHandler = { [weak self, weak c] _, _ in if let c { self?.read(c) } }
        if pad == nil { pad = c }; gestures()
    }
    private func read(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        var v = ["up": g.dpad.up.value, "down": g.dpad.down.value, "left": g.dpad.left.value, "right": g.dpad.right.value, "lx": g.leftThumbstick.xAxis.value, "ly": g.leftThumbstick.yAxis.value, "rx": g.rightThumbstick.xAxis.value, "ry": g.rightThumbstick.yAxis.value]
        let b = c.physicalInputProfile.buttons; for p in padInputs where !p.element.isEmpty { v[p.id] = b[p.element]?.value }
        let id = ObjectIdentifier(c); pads(id, padState(v, was: states[id] ?? [], stick: map.stick, swap: swaps(c)))
        if active == id, pad !== c { pad = c }
    }
    // The controller that pressed something last is the one that plays
    func pads(_ id: ObjectIdentifier, _ now: Set<String>) {
        let was = states[id] ?? [], fresh = now.subtracting(was); states[id] = now
        if id != active { if fresh.isEmpty { return }; release(1); active = id }
        for i in was.subtracting(now) { change(i, false, 1) }
        for i in fresh.sorted(by: { a, b in map.sets[1][a] == comboJob && map.sets[1][b] != comboJob }) { change(i, true, 1) }
    }
    func gone(_ id: ObjectIdentifier) { states[id] = nil; if active == id { release(1); active = nil } }
    // Nintendo's letters are already where the SNES has them, and PlayStation has none
    private func swaps(_ c: GCController) -> Bool { map.byLabel && !(c.extendedGamepad is GCDualShockGamepad || c.extendedGamepad is GCDualSenseGamepad) && !["Switch", "Joy-Con", "Nintendo"].contains { c.productCategory.contains($0) } }
    // macOS keeps Home, and a long press of Share or Options, for itself. Ask for the ones in use, and for all while mapping
    private func gestures() {
        for c in GCController.controllers() { let b = c.physicalInputProfile.buttons; for p in padInputs { if let e = b[p.element] { let mine = catching != nil || map.sets[1][p.id] != nil || map.sets[1]["+" + p.id] != nil; e.preferredSystemGestureState = mine ? .disabled : .enabled } } }
    }

    // names, from the controller itself if there is one
    private func element(_ i: String) -> GCControllerElement? {
        guard let c = pad, let g = c.extendedGamepad else { return nil }
        switch i { case "up": return g.dpad.up; case "down": return g.dpad.down; case "left": return g.dpad.left; case "right": return g.dpad.right; default: break }
        let twin = swaps(c) ? ["south": "east", "east": "south", "west": "north", "north": "west"][i] ?? i : i
        return padInputs.first { $0.id == twin && !$0.element.isEmpty }.flatMap { c.physicalInputProfile.buttons[$0.element] }
    }
    func name(_ i: String) -> String {
        if device == 0 { return keyName(i) }
        if i.hasPrefix("+") { return (map.inputs(comboJob, 1).first.map(name) ?? "Combo Button") + " + " + name(String(i.dropFirst())) }
        return element(i)?.localizedName ?? padInputs.first { $0.id == i }?.name ?? i
    }
    func symbols(_ i: String) -> [String] {
        if i.hasPrefix("+") { return (map.inputs(comboJob, 1).first.map(symbols) ?? ["questionmark.circle"]) + symbols(String(i.dropFirst())) }
        return [element(i)?.sfSymbolsName ?? padInputs.first { $0.id == i }?.symbol ?? "circle"]
    }
}
