// Checks keys and controllers without any hardware: build/mapping
import Foundation
import GameController

var bad = 0
func check(_ ok: Bool, _ t: String, line: Int = #line) { if !ok { bad += 1 }; print(ok ? "ok  " : "FAIL", t, ok ? "" : "(line \(line))") }
func job(_ k: String) -> Int { jobs.firstIndex { $0.key == k }! }

@main struct Tests {
    static func main() {
        let a = job("a"), b = job("b"), select = job("select"), pause = job("pause"), fast = job("fast"), save = job("save")
        // defaults
        let m = Mapping()
        let old: [String: Int] = ["126": 0, "125": 1, "123": 2, "124": 3, "7": 4, "6": 5, "1": 6, "0": 7, "12": 8, "13": 9, "36": 10]
        check(old.allSatisfy { m.sets[0][$0.key] == $0.value } && m.sets[0]["56"] == select && m.sets[0]["60"] == select, "today's keys are the defaults")
        check((0..<12).allSatisfy { j in (0...1).allSatisfy { !m.inputs(j, $0).isEmpty } }, "every SNES button has a key and a controller button")
        check((12..<22).allSatisfy { !m.inputs($0, 1).isEmpty }, "every app job can be reached from a controller")
        check((0...1).allSatisfy { d in m.sets[d].keys.allSatisfy { Mapping.usable($0, d) } }, "defaults only use usable inputs")
        // remap and conflicts
        var n = m; check(n.assign("40", to: a, 0) == nil && n.sets[0]["40"] == a && n.sets[0]["7"] == nil, "a free key moves the job")
        n = m; check(n.assign("49", to: a, 0) == pause && n.inputs(a, 0) == ["49"] && n.inputs(pause, 0) == ["7"], "a taken key is exchanged")
        n = m; n.clear(save, 1); check(n.assign("east", to: save, 1) == a && n.inputs(a, 1).isEmpty, "nothing to exchange leaves the other one unset")
        n = m; _ = n.assign("l2", to: pause, 1); check(n.inputs(comboJob, 1).isEmpty && n.inputs(pause, 1) == ["l2"], "the combo button never becomes a combo")
        n = m; check(n.assign("7", to: a, 0) == nil && n == m, "the same key again changes nothing")
        // saving
        n = m; _ = n.assign("49", to: a, 0); n.clear(save, 1); n.byLabel = true; n.stick = false
        check(Mapping(saved: n.saved) == n, "saved and read back")
        check(PropertyListSerialization.propertyList(n.saved, isValidFor: .xml), "fits in UserDefaults")
        check(Mapping(saved: nil) == m && Mapping(saved: "x") == m && Mapping(saved: ["keyboard": 5, "controller": ["a": 7]] as [String: Any]) == m, "missing or bad data gives the defaults")
        let odd = Mapping(saved: ["keyboard": ["a": ["53", "999", "zz"], "b": ["49"], "nonsense": ["1"]], "controller": ["a": ["+l2"], "combo": ["+east"], "b": []], "matchLabels": "maybe"] as [String: Any])
        check(odd.inputs(a, 0) == ["7"] && odd.inputs(b, 0) == ["49"] && odd.inputs(pause, 0).isEmpty && !odd.byLabel, "bad keys are skipped, and one key never does two things")
        check(odd.inputs(comboJob, 1) == ["l2"] && odd.inputs(b, 1).isEmpty, "a cleared button stays cleared")
        // position, letter, and sticks
        check(padState(["south": 1], was: [], stick: true, swap: false) == ["south"] && padState(["south": 1, "west": 1], was: [], stick: true, swap: true) == ["east", "north"], "position or letter")
        check(padState(["lx": 0.45], was: [], stick: true, swap: false).isEmpty && padState(["lx": 0.55], was: [], stick: true, swap: false) == ["right"], "the stick presses past half")
        check(padState(["lx": 0.45], was: ["right"], stick: true, swap: false) == ["right"] && padState(["lx": 0.35], was: ["right"], stick: true, swap: false).isEmpty, "and lets go a little later")
        check(padState(["lx": 0.71, "ly": -0.71], was: [], stick: true, swap: false) == ["right", "down"], "diagonals")
        check(padState(["lx": 1, "rx": -1], was: [], stick: false, swap: false) == ["rleft"], "the left stick can be off")
        // modifiers
        check(modifierDown(56, 0x20002) && !modifierDown(60, 0x20002) && modifierDown(60, 0x20006) && !modifierDown(56, 0) && modifierDown(56, 0x20000), "left and right Shift are told apart")

        // held buttons
        var log: [String] = [], live = true
        func made(_ m: Mapping = Mapping()) -> Input { let i = Input(store: nil); i.map = m; i.send = { log.append(($1 ? "+" : "-") + jobs[$0].key) }; i.live = { live }; log = []; return i }
        func did(_ l: [String], _ t: String, line: Int = #line) { check(log == l, t + (log == l ? "" : " \(log)"), line: line); log = [] }
        var i = made(); let p1 = ObjectIdentifier(Pretend.one), p2 = ObjectIdentifier(Pretend.two)
        i.key(7, true); i.key(7, true, again: true); i.key(7, false); did(["+a", "-a"], "key repeat is ignored")
        i.key(47, true); i.key(47, true, again: true); i.key(47, false); did(["+frame", "+frame", "-frame"], "except for the next frame")
        i.flags(56, 0x20002); i.flags(60, 0x20006); i.flags(56, 0x20004); i.flags(60, 0); did(["+select", "-select"], "both Shift keys hold one button until both are up")
        i.key(7, true); i.flags(55, 0x100008); did(["+a", "-a"], "Command lets go of the keys")
        i.key(7, true); i.pads(p1, ["east"]); i.key(7, false); i.pads(p1, []); did(["+a", "-a"], "key and controller together")
        i.pads(p1, ["r2"]); i.pads(p1, []); did(["+fast", "-fast"], "fast while held")
        i.pads(p1, ["l2"]); i.pads(p1, ["l2", "r1"]); i.pads(p1, ["r1"]); i.pads(p1, []); did(["+combo", "+save", "-combo", "-save"], "a combo does not press R")
        i.pads(p1, ["l2", "r1"]); i.pads(p1, []); check(log.contains("+save") && !log.contains("+r"), "also when both arrive at once"); log = []
        i.pads(p1, ["l2", "south", "l3"]); i.pads(p1, []); check(!log.contains("+b"), "an input without a job does nothing"); log = []
        i.pads(p1, ["right"]); i.pads(p1, ["right", "l2"]); i.pads(p1, []); did(["+right", "+combo", "-right", "-combo"].sorted(), "a held direction keeps its job", sort: &log)
        i.pads(p1, ["east", "up"]); log = []; i.gone(p1); check(Set(log) == ["-a", "-up"] && i.held.isEmpty, "disconnecting lets go"); log = []
        i.pads(p1, ["east"]); i.pads(p2, []); i.pads(p2, ["south"]); did(["+a", "-a", "+b"], "the last controller pressed takes over")
        i.pads(p1, ["east"]); did([], "a button still held on the other one does not"); i.gone(p2); did(["-b"], "and lets go when it leaves"); i.gone(p1)
        i.key(7, true); i.release(); i.key(7, true, again: true); i.key(7, false); did(["+a", "-a"], "losing focus lets go, and repeats do not press again")
        live = false; i.pads(p1, ["east"]); check(!log.contains("+a") && i.held.values.contains(a), "in the Controls window presses only light up"); i.pads(p1, []); live = true

        // mapping by pressing
        i = made(); i.start(a); i.key(49, true); i.key(49, false); check(log.isEmpty && i.map.inputs(a, 0) == ["49"] && i.catching == nil && i.note.contains("Pause"), "the pressed key is assigned, not played"); i.undo(); check(i.map == Mapping(), "undo")
        i.start(a); i.pads(p1, ["south"]); i.pads(p1, []); check(i.catching == a && i.map == Mapping(), "a controller does not answer for the keyboard"); i.stop()
        i.start(a); i.flags(58, 0x80020); i.flags(58, 0); check(i.map.inputs(a, 0) == ["58"], "Option as a button")
        i.device = 1; i.start(fast); i.pads(p1, ["l2"]); check(i.catching == fast, "the combo button waits"); i.pads(p1, ["l2", "north"]); check(i.map.inputs(fast, 1) == ["+north"], "a combo is assigned"); i.pads(p1, [])
        i.start(fast); i.pads(p1, ["l2"]); i.pads(p1, []); check(i.map.inputs(fast, 1) == ["l2"] && i.map.inputs(comboJob, 1).isEmpty, "the combo button alone is assigned when let go")
        i.reset(); check(i.map.sets[1] == Mapping().sets[1] && i.map.inputs(a, 0) == ["58"], "reset only touches what is shown")
        i.startAll(); for x in ["up", "down", "left", "right", "east", "south", "north", "west", "l1", "r1", "options", "menu"] { i.pads(p1, [x]); i.pads(p1, []) }
        check(i.catching == nil && i.map.inputs(b, 1) == ["east"] && i.map.inputs(a, 1) == ["south"], "set all")
        i.start(a); i.release(); i.stop(); check(i.catching == nil, "cancel"); i.clear(a); check(i.map.inputs(a, 1).isEmpty, "clear")
        // defaults on disk, in a place of its own
        let d = UserDefaults(suiteName: "neosnes.check")!; d.removePersistentDomain(forName: "neosnes.check"); let x = Input(store: d); x.start(a); x.key(40, true)
        check(Input(store: d).map.inputs(a, 0) == ["40"], "kept in UserDefaults"); d.removePersistentDomain(forName: "neosnes.check")
        print("names:", ["7", "47", "33", "44", "126", "36", "82"].map(keyName), "\n", bad == 0 ? "All good" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
        func did(_ l: [String], _ t: String, sort: inout [String]) { check(sort.sorted() == l, t); sort = [] }
    }
}
final class Pretend { static let one = Pretend(), two = Pretend() }
