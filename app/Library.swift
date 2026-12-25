import SwiftUI
import SQLite3

struct Rom: Hashable { let url: URL, name, title, chip, region, inside: String; let score: Int, hack: Bool }
struct Game: Identifiable, Hashable {
    let title: String, roms: [Rom], genre, kind: String, cover: URL?
    var id: String { title }
    var best: Rom { roms[0] }
    var chip: String { best.chip }
    var region: String { best.region }
    var played: Date { roms.compactMap { model.played[$0.name] }.max() ?? .distantPast }
    var words: String { plain(([title, genre, kind, chip, chip.isEmpty ? "" : "chip"] + roms.flatMap { [$0.name, $0.region] }).joined(separator: " ")) }
}
// lower case letters and digits only, so "sa1" finds "SA-1" and "megaman" finds "Mega Man"
func plain(_ s: String) -> String { String(String.UnicodeScalarView(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })) }

// ---------------------------------------------------------------- what a game file is
// The chip and the name inside the game, by the same rules as the core (memmap.cpp)
func header(_ u: URL) -> (chip: String, name: String) {
    guard let d = try? Data(contentsOf: u, options: .mappedIfSafe), d.count > 0x8000 else { return ("", "") }
    let skip = d.count % 1024 == 512 ? 512 : 0
    func at(_ i: Int) -> Int { let k = i + skip; return k < d.count ? Int(d[d.startIndex + k]) : 0 }
    func score(_ h: Int) -> Int {
        guard d.count >= skip + h + 0x50 else { return -99 }
        var s = 0; let map = at(h + 0x25), sum = at(h + 0x2E) | at(h + 0x2F) << 8, inv = at(h + 0x2C) | at(h + 0x2D) << 8, start = at(h + 0x4C) | at(h + 0x4D) << 8
        if sum + inv == 0xFFFF { s += 4 }
        if h == 0x7FB0 ? map & 0xF != 1 && map & 0xF != 5 : map & 0xF == 1 || map & 0xF == 5 || map & 0xF == 0xA { s += 2 }
        if start < 0x8000 { s -= 6 }
        if (0x10..<0x25).allSatisfy({ (0x20..<0x7F).contains(at(h + $0)) }) { s += 2 }
        if at(h + 0x27) < 0x10, at(h + 0x28) < 8 { s += 1 }
        return s
    }
    let h = [0x7FB0, 0xFFB0, 0x40FFB0].max { score($0) < score($1) }!
    let name = String(bytes: (0x10..<0x25).map { UInt8(at(h + $0)) }.filter { $0 >= 0x20 && $0 < 0x7F }, encoding: .ascii) ?? ""
    let type = at(h + 0x26), speed = at(h + 0x25)
    switch (type, speed) {
    case (3, 0x30): return ("DSP-4", name)
    case (5, 0x20): return ("DSP-2", name)
    case (5, 0x30) where at(h + 0x2A) == 0xB2: return ("DSP-3", name)
    case (3, _), (5, _): return ("DSP-1", name)
    case (0x55, 0x35): return ("S-RTC", name)
    case (0xF9, 0x3A), (0xF5, 0x3A): return ("SPC7110", name)
    case (0x25, 0x30): return ("OBC1", name)
    case (0x34, 0x23), (0x35, 0x23): return ("SA-1", name)
    case (0x13, 0x20), (0x14, 0x20), (0x15, 0x20), (0x1A, 0x20), (0x13, 0x30), (0x14, 0x30), (0x15, 0x30), (0x1A, 0x30): return ("Super FX", name)
    case (0x43, 0x32), (0x45, 0x32): return ("S-DD1", name)
    case (0xF5, 0x30): return ("ST018", name)
    case (0xF6, 0x30): return (at(0x7FD7) == 9 ? "ST011" : "ST010", name)
    case (0xF3, 0x20): return ("CX4", name)
    default: return ("", name)
    }
}
func rom(_ u: URL) -> Rom {
    let n = u.deletingPathExtension().lastPathComponent, cut = n.firstIndex { $0 == "(" || $0 == "[" } ?? n.endIndex, tags = String(n[cut...]), h = header(u)
    var t = n[..<cut].trimmingCharacters(in: .whitespaces); if let r = t.range(of: ", The") { t = "The " + t.replacingCharacters(in: r, with: "") }
    let places = [("USA", ["(U)", "(JU)", "(UE)", "USA"]), ("Europe", ["(E)", "(G)", "(F)", "(S)", "(I)", "(EU)", "Europe", "Germany", "France", "Spain"]), ("Japan", ["(J)", "Japan"])]
    let region = places.first { $0.1.contains { tags.contains($0) } }?.0 ?? ""
    var s = 0; if tags.contains("[!]") { s += 4 }; if !tags.contains("[") { s += 3 }; s += ["USA": 3, "Europe": 2, "Japan": 1][region] ?? 0
    for (k, v) in [("[b", 6), ("[h", 5), ("[t", 5), ("[f", 4), ("[o", 4), ("[a", 1), ("[T", 2), ("Beta", 4), ("Sample", 4), ("Hack", 3)] where tags.contains(k) { s -= v }
    return Rom(url: u, name: n, title: t.isEmpty ? n : t, chip: h.chip, region: region, inside: h.name, score: s, hack: tags.contains("Hack"))
}
// Box art OpenEmu already has, read from a copy of its list
func openEmuCovers(_ base: URL) -> [String: URL] {
    let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? fm.removeItem(at: tmp) }
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    for x in ["", "-wal"] { try? fm.copyItem(at: base.appendingPathComponent("Library.storedata" + x), to: tmp.appendingPathComponent("l" + x)) }
    var db: OpaquePointer?, q: OpaquePointer?, out: [String: URL] = [:]; defer { sqlite3_finalize(q); sqlite3_close(db) }
    guard sqlite3_open(tmp.appendingPathComponent("l").path, &db) == SQLITE_OK, sqlite3_prepare_v2(db, "select r.ZLOCATION, i.ZRELATIVEPATH from ZROM r join ZGAME g on r.ZGAME=g.Z_PK join ZIMAGE i on g.ZBOXIMAGE=i.Z_PK", -1, &q, nil) == SQLITE_OK else { return [:] }
    while sqlite3_step(q) == SQLITE_ROW { if let a = sqlite3_column_text(q, 0), let b = sqlite3_column_text(q, 1), let p = String(cString: a).removingPercentEncoding { out[(p as NSString).lastPathComponent] = base.appendingPathComponent("Artwork/" + String(cString: b)) } }
    return out
}
let support = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NEO_HOME"] ?? NSHomeDirectory() + "/Library/Application Support/NeoSNES")
func readLibrary(_ folders: [URL]) -> [Game] {
    let fm = FileManager.default, emu = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OpenEmu/Game Library")
    var files: [URL] = []
    for f in [emu.appendingPathComponent("roms")] + folders { let e = fm.enumerator(at: f, includingPropertiesForKeys: nil, options: .skipsHiddenFiles); while let u = e?.nextObject() as? URL { if ["smc", "sfc"].contains(u.pathExtension.lowercased()) { files.append(u) } } }
    files = Array(Set(files)); var roms = [Rom?](repeating: nil, count: files.count)
    roms.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b; DispatchQueue.concurrentPerform(iterations: files.count) { b[$0] = rom(files[$0]) } }
    let art = openEmuCovers(emu), genres = ((try? String(contentsOfFile: Bundle.main.resourcePath! + "/Genres.txt", encoding: .utf8)) ?? "").split(separator: "\n").filter { !$0.hasPrefix("#") }.flatMap { l -> [(String, String)] in
        let p = l.components(separatedBy: ": "); return p.count < 2 ? [] : p[1].components(separatedBy: ";").map { (plain($0), p[0]) } }.sorted { $0.0.count > $1.0.count }
    func genre(_ s: String) -> String? { let k = plain(s); return k.isEmpty ? nil : genres.first { k.hasPrefix($0.0) || k.hasPrefix("the" + $0.0) }?.1 }
    return Dictionary(grouping: roms.compactMap { $0 }) { plain($0.title) }.values.map { g in
        let r = g.sorted { ($0.score, $1.name) > ($1.score, $0.name) }, b = r[0]
        let own = ["Covers", "Pictures"].map { support.appendingPathComponent("\($0)/\(plain(b.title)).png") }.filter { fm.fileExists(atPath: $0.path) }
        let box = r.lazy.compactMap { art[$0.url.lastPathComponent] }.first { fm.fileExists(atPath: $0.path) }
        return Game(title: b.title, roms: r, genre: genre(b.title) ?? genre(b.inside) ?? genre(String(b.name.drop { $0 != "(" })) ?? "Other", kind: b.title.hasPrefix("BS ") ? "Satellaview" : r.allSatisfy(\.hack) ? "Fan Hacks" : "Games", cover: own.first { $0.path.contains("/Covers/") } ?? box ?? own.first)
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
}

// ---------------------------------------------------------------- browser
extension Model {
    func inCategory(_ g: Game, _ c: String) -> Bool {
        let p = c.components(separatedBy: ":")
        switch p[0] { case "all": return true; case "recent": return g.played > .distantPast; case "fav": return favorites.contains(g.id); case "kind": return g.kind == p[1]; case "genre": return g.genre == p[1] && g.kind == "Games"; case "chip": return g.chip == p[1]; case "region": return g.roms.contains { $0.region == p[1] } && g.kind == "Games"; default: return false }
    }
    var shown: [Game] {
        let w = query.split(separator: " ").map { plain(String($0)) }.filter { !$0.isEmpty }
        let chips = Set(games.map { plain($0.chip) }) // the name of a chip finds that chip only
        let r = games.filter { g in w.isEmpty ? inCategory(g, category) : { let t = g.words, c = plain(g.chip); return w.allSatisfy { chips.contains($0) ? c == $0 : t.contains($0) } }() }
        if !w.isEmpty { // the closest name first, and games before hacks of them
            let k = plain(query); func rank(_ g: Game) -> Int { let t = plain(g.title); return (t == k ? 0 : t.hasPrefix(k) ? 2 : t.contains(k) ? 4 : 6) + (g.kind == "Games" ? 0 : 1) }
            return r.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        }
        return category == "recent" ? r.sorted { $0.played > $1.played } : r
    }
    func setCover(_ g: Game) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.message = "Choose a cover for \(g.title)"; guard p.runModal() == .OK, let u = p.url, let i = NSImage(contentsOf: u), let t = i.tiffRepresentation, let d = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return }
        let to = support.appendingPathComponent("Covers/\(plain(g.title)).png"); try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: to); Thumb.cache.removeAllObjects(); loadLibrary()
    }
}
struct Categories: View {
    @Bindable var m = model
    func item(_ t: String, _ i: String, _ k: String) -> some View {
        let n = m.games.lazy.filter { m.inCategory($0, k) }.count
        return Group { if n > 0 || k == "all" { Row(title: t, icon: i, count: n, on: m.category == k && m.query.isEmpty) { m.query = ""; m.category = k } } }
    }
    func head(_ t: String) -> some View { Text(t).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                item("All", "square.grid.2x2", "all"); item("Recently Played", "clock", "recent"); item("Favorites", "star", "fav")
                head("Type"); item("Games", "gamecontroller", "kind:Games"); item("Fan Hacks", "wrench.and.screwdriver", "kind:Fan Hacks"); item("Satellaview", "antenna.radiowaves.left.and.right", "kind:Satellaview")
                head("Genre"); ForEach(Set(m.games.filter { $0.kind == "Games" }.map(\.genre)).sorted { ($0 == "Other" ? 1 : 0, $0) < ($1 == "Other" ? 1 : 0, $1) }, id: \.self) { item($0, "tag", "genre:" + $0) }
                head("Extra Chip"); ForEach(Set(m.games.map(\.chip)).subtracting([""]).sorted(), id: \.self) { item($0, "cpu", "chip:" + $0) }
                head("Region"); ForEach(["USA", "Europe", "Japan"], id: \.self) { item($0, "globe", "region:" + $0) }
            }.padding(.horizontal, edge - 8).padding(.vertical, edge)
        }.frame(width: 232).background(Color(nsColor: .windowBackgroundColor))
    }
}
struct Thumb: View {
    static let cache = NSCache<NSURL, NSImage>()
    let game: Game, size: CGFloat
    @State var image: NSImage?
    var body: some View {
        ZStack {
            if let i = image { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: size > 60 ? 6 : 3)).shadow(color: .black.opacity(0.4), radius: size > 60 ? 4 : 0, y: 2) }
            else if game.cover == nil {
                let hue = Double(game.genre.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 24) / 24
                RoundedRectangle(cornerRadius: size > 60 ? 6 : 3).fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.45, brightness: 0.42), Color(hue: hue, saturation: 0.55, brightness: 0.2)], startPoint: .top, endPoint: .bottom))
                    .overlay { if size > 60 { Text(game.title).font(.system(size: 14, weight: .semibold, design: .rounded)).multilineTextAlignment(.center).lineLimit(4).foregroundStyle(.white.opacity(0.9)).padding(10) } }.aspectRatio(1.4, contentMode: .fit)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).task(id: game.cover) {
            guard let u = game.cover else { image = nil; return }; if let i = Self.cache.object(forKey: u as NSURL) { image = i; return }
            let c = await Task.detached { () -> CGImage? in guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }; return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) }.value
            if let c { let i = NSImage(cgImage: c, size: .zero); Self.cache.setObject(i, forKey: u as NSURL); image = i }
        }
    }
}
struct Chip: View { let name: String; var body: some View { Text(name).font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1.5).background(Capsule().fill(Color.accentColor.opacity(0.28))).fixedSize().help("This game has the \(name) chip in its cartridge") } }
struct GameMenu: View {
    let g: Game; @Bindable var m = model
    var body: some View {
        Button("Play") { m.open(g.best.url) }
        if g.roms.count > 1 { Menu("Play Another Version") { ForEach(g.roms, id: \.self) { r in Button(r.name) { m.open(r.url) } } } }
        Divider()
        Button(m.favorites.contains(g.id) ? "Remove from Favorites" : "Add to Favorites") { m.favorites.formSymmetricDifference([g.id]) }
        Button("Choose Cover…") { m.setCover(g) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([g.best.url]) }
    }
}
struct Card: View {
    let g: Game; @Bindable var m = model; @State var over = false
    var body: some View {
        Button { m.open(g.best.url) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Thumb(game: g, size: 160).frame(height: 128)
                VStack(alignment: .leading, spacing: 3) {
                    Text(g.title).font(.callout.weight(.medium)).lineLimit(1)
                    HStack(spacing: 5) { Text(g.genre).lineLimit(1); if !g.chip.isEmpty { Chip(name: g.chip) }; Spacer(minLength: 0); if m.favorites.contains(g.id) { Image(systemName: "star.fill").foregroundStyle(.yellow) } }.font(.caption).foregroundStyle(.secondary).frame(height: 16)
                }
            }.padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(over ? 0.10 : 0.04))).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.contextMenu { GameMenu(g: g) }.help(g.roms.count > 1 ? "\(g.best.name)\nRight-click for \(g.roms.count - 1) other version\(g.roms.count == 2 ? "" : "s")" : g.best.name)
    }
}
struct Library: View {
    @Bindable var m = model
    @State var order = [KeyPathComparator(\Game.title, comparator: .localizedStandard)]
    @State var pick: Set<String> = []
    @FocusState var typing: Bool
    var body: some View {
        let list = m.shown
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search by name, chip, genre, or region", text: $m.query).textFieldStyle(.plain).focused($typing).onSubmit { if let g = list.first { m.open(g.best.url) } }
                    if !m.query.isEmpty { Button { m.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Clear the search") }
                }.padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
                Text("\(list.count) game\(list.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary).fixedSize()
                Picker("", selection: $m.grid) { Image(systemName: "square.grid.2x2").tag(true).help("Covers"); Image(systemName: "list.bullet").tag(false).help("List") }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Menu { Button("Open File…") { m.choose() }; Button("Add Folder…") { m.addFolder() }; if !m.folders.isEmpty { Divider(); ForEach(m.folders, id: \.self) { f in Button("Stop Listing \(f.lastPathComponent)") { m.folders.removeAll { $0 == f }; m.loadLibrary() } } } } label: { Image(systemName: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Open a file or add a folder of games")
            }.padding(.horizontal, edge).padding(.vertical, 12)
            if !m.message.isEmpty { Text(m.message).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, edge).padding(.bottom, 10) }
            Divider()
            if list.isEmpty {
                ContentUnavailableView(m.loading ? "Reading Your Games…" : m.games.isEmpty ? "No Games Yet" : "No Games Found", systemImage: m.games.isEmpty ? "gamecontroller" : "magnifyingglass", description: Text(m.loading ? "" : m.games.isEmpty ? "Add a folder with the + button. Games in OpenEmu show up by themselves." : "Try a shorter search or another category.")).frame(maxHeight: .infinity)
            } else if m.grid {
                ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 12)], spacing: 12) { ForEach(list) { Card(g: $0) } }.padding(edge) }
            } else {
                Table(list.sorted(using: order), selection: $pick, sortOrder: $order) {
                    TableColumn("Name", value: \.title, comparator: .localizedStandard) { g in HStack(spacing: 8) { Thumb(game: g, size: 26).frame(width: 34, height: 24); Text(g.title).lineLimit(1); if m.favorites.contains(g.id) { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) } } }.width(min: 180, ideal: 320)
                    TableColumn("Genre", value: \.genre).width(min: 70, ideal: 110)
                    TableColumn("Extra Chip", value: \.chip) { g in if !g.chip.isEmpty { Chip(name: g.chip) } }.width(min: 70, ideal: 84)
                    TableColumn("Region", value: \.region).width(min: 50, ideal: 64)
                    TableColumn("Versions", value: \.roms.count) { g in Text("\(g.roms.count)").foregroundStyle(.secondary) }.width(min: 50, ideal: 58)
                    TableColumn("Last Played", value: \.played) { g in if g.played > .distantPast { Text(g.played, format: .relative(presentation: .named)).foregroundStyle(.secondary) } }.width(min: 70, ideal: 100)
                }.contextMenu(forSelectionType: String.self) { s in if let g = list.first(where: { s.contains($0.id) }) { GameMenu(g: g) } } primaryAction: { s in if let g = list.first(where: { s.contains($0.id) }) { m.open(g.best.url) } }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).onAppear { DispatchQueue.main.async { typing = true } }
    }
}
