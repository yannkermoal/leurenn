import AppKit

// Met en page la fenêtre de l'image disque : fond avec flèche, l'app à gauche, Applications à droite.
// Usage : diskimagelayout <volume monté en écriture> <nom de l'app.app>
// Le fichier .DS_Store est écrit directement : pas de Finder à piloter, donc aucune autorisation demandée.

let volume = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let appName = CommandLine.arguments[2]
let size = NSSize(width: 660, height: 400)
let titleBar: CGFloat = 28
let iconSize = 128
let appCenter = (x: 175, y: 190), applicationsCenter = (x: 485, y: 190)

// MARK: Fond

func drawBackground() {
    let full = NSRect(origin: .zero, size: size)
    NSGradient(starting: NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.17, alpha: 1),
               ending: NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.07, alpha: 1))!.draw(in: full, angle: -90)

    // Socles des icônes. Le Finder écrit les noms en noir ou en blanc selon le thème : le gris moyen se lit avec les deux.
    for center in [appCenter, applicationsCenter] {
        let tile = NSRect(x: CGFloat(center.x) - 98, y: size.height - CGFloat(center.y) - 108, width: 196, height: 200)
        let shape = NSBezierPath(roundedRect: tile, xRadius: 28, yRadius: 28)
        NSColor(calibratedWhite: 1, alpha: 0.05).setFill(); shape.fill()
        NSColor(calibratedWhite: 1, alpha: 0.14).setStroke(); shape.lineWidth = 1; shape.stroke()
        let label = NSRect(x: CGFloat(center.x) - 72, y: size.height - CGFloat(center.y) - 97, width: 144, height: 28)
        NSColor(srgbRed: 0.47, green: 0.47, blue: 0.50, alpha: 1).setFill()
        NSBezierPath(roundedRect: label, xRadius: 14, yRadius: 14).fill()
    }

    // Flèche aux couleurs de l'app.
    let y = size.height - CGFloat(appCenter.y), left: CGFloat = 292, right: CGFloat = 368
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    context.setLineWidth(9); context.setLineCap(.round); context.setLineJoin(.round)
    context.move(to: CGPoint(x: left, y: y)); context.addLine(to: CGPoint(x: right, y: y))
    context.move(to: CGPoint(x: right - 22, y: y + 22)); context.addLine(to: CGPoint(x: right, y: y))
    context.addLine(to: CGPoint(x: right - 22, y: y - 22))
    context.replacePathWithStrokedPath(); context.clip()
    NSGradient(starting: NSColor(calibratedRed: 0.45, green: 0.42, blue: 1, alpha: 1),
               ending: NSColor(calibratedRed: 0.98, green: 0.40, blue: 0.62, alpha: 1))!
        .draw(in: NSRect(x: left - 6, y: y - 30, width: right - left + 12, height: 60), angle: 0)
    context.restoreGState()

    func line(_ text: String, _ font: NSFont, _ white: CGFloat, top: CGFloat) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(calibratedWhite: white, alpha: 1)])
        string.draw(at: NSPoint(x: (size.width - string.size().width) / 2, y: size.height - top - string.size().height))
    }
    line("Glissez Touch Present sur Applications", .systemFont(ofSize: 19, weight: .semibold), 0.96, top: 30)
    line("Drag Touch Present onto Applications", .systemFont(ofSize: 13), 0.62, top: 334)
}

func bitmap(scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawBackground()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let folder = volume.appendingPathComponent(".background", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let picture = folder.appendingPathComponent("fond.tiff")
// Les deux densités dans le même fichier : net sur un écran Retina comme sur un vidéoprojecteur.
let image = NSImage(size: size)
image.addRepresentation(bitmap(scale: 1))
image.addRepresentation(bitmap(scale: 2))
try image.tiffRepresentation(using: .lzw, factor: 0)!.write(to: picture)

// MARK: Alias du fond (le Finder retrouve l'image par lui)

extension Data {
    /// Ajoute un entier, octet de poids fort en tête.
    mutating func be<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
}

/// Alias « classique » (version 2), le format que le Finder lit pour l'image de fond.
func aliasRecord(to file: URL, in volume: URL) throws -> Data {
    let fm = FileManager.default
    func number(_ url: URL) throws -> UInt32 { (try fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as! NSNumber).uint32Value }
    // Dates comptées depuis 1904.
    func created(_ url: URL) throws -> UInt32 {
        UInt32((try fm.attributesOfItem(atPath: url.path)[.creationDate] as! Date).timeIntervalSince1970 + 2_082_844_800)
    }
    let volumeName = volume.lastPathComponent, folder = file.deletingLastPathComponent()
    var d = Data()
    func pascal(_ text: String, _ length: Int) {
        let bytes = Array(text.utf8.prefix(length))
        d.append(UInt8(bytes.count)); d.append(contentsOf: bytes); d.append(Data(count: length - bytes.count))
    }
    func tag(_ id: UInt16, _ content: Data) {
        d.be(id); d.be(UInt16(content.count)); d.append(content)
        if content.count % 2 == 1 { d.append(0) }
    }
    func utf16(_ text: String) -> Data { var t = Data(); t.be(UInt16(text.utf16.count)); text.utf16.forEach { t.be($0) }; return t }

    d.be(UInt32(0)); d.be(UInt16(0)); d.be(UInt16(2)); d.be(UInt16(0))   // appli, taille (remplie à la fin), version, « fichier »
    pascal(volumeName, 27); d.be(try created(volume)); d.append(contentsOf: Array("H+".utf8)); d.be(UInt16(5))   // disque éjectable
    d.be(try number(folder)); pascal(file.lastPathComponent, 63); d.be(try number(file)); d.be(try created(file))
    d.append(Data(count: 8)); d.be(UInt16.max); d.be(UInt16.max); d.be(UInt32(0)); d.be(UInt16(0)); d.append(Data(count: 10))
    var parent = Data(); parent.be(try number(folder))
    tag(0, Data(folder.lastPathComponent.utf8))
    tag(1, parent)
    tag(2, Data("\(volumeName):\(folder.lastPathComponent):\(file.lastPathComponent)".utf8))
    tag(14, utf16(file.lastPathComponent)); tag(15, utf16(volumeName))
    tag(18, Data("/\(folder.lastPathComponent)/\(file.lastPathComponent)".utf8)); tag(19, Data("/Volumes/\(volumeName)".utf8))
    d.be(UInt16.max); d.be(UInt16(0))
    var length = Data(); length.be(UInt16(d.count))
    d.replaceSubrange(4..<6, with: length)
    return d
}

// MARK: .DS_Store

func plist(_ value: [String: Any]) throws -> Data { try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) }

func record(_ name: String, _ code: String, _ type: String, _ content: Data) -> Data {
    var d = Data()
    d.be(UInt32(name.utf16.count)); name.utf16.forEach { d.be($0) }
    d.append(contentsOf: Array(code.utf8)); d.append(contentsOf: Array(type.utf8))
    if type == "blob" { d.be(UInt32(content.count)) }
    d.append(content)
    return d
}

func position(_ x: Int, _ y: Int) -> Data {
    var d = Data(); d.be(UInt32(x)); d.be(UInt32(y)); d.be(UInt32.max); d.be(UInt32(0xFFFF_0000)); return d
}

let window: [String: Any] = ["ShowStatusBar": false, "ShowToolbar": false, "ShowTabView": false, "ShowPathbar": false,
                             "ShowSidebar": false, "ContainerShowSidebar": false, "PreviewPaneVisibility": false, "SidebarWidth": 0,
                             "WindowBounds": "{{240, 220}, {\(Int(size.width)), \(Int(size.height + titleBar))}}"]
let icons: [String: Any] = ["viewOptionsVersion": 1, "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0,
                            "backgroundColorBlue": 1.0, "backgroundImageAlias": try aliasRecord(to: picture, in: volume),
                            "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "arrangeBy": "none", "showIconPreview": true,
                            "showItemInfo": false, "labelOnBottom": true, "textSize": 13.0, "iconSize": Double(iconSize),
                            "scrollPositionX": 0.0, "scrollPositionY": 0.0]
var one = Data(); one.be(UInt32(1))
let bookmark = try picture.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

// Triés par nom puis par code, comme le Finder les attend.
let records = [
    record(".", "bwsp", "blob", try plist(window)),
    record(".", "icvl", "type", Data("icnv".utf8)),
    record(".", "icvp", "blob", try plist(icons)),
    record(".", "pBBk", "blob", bookmark),
    record(".", "vSrn", "long", one),
    record("Applications", "Iloc", "blob", position(applicationsCenter.x, applicationsCenter.y)),
    record(appName, "Iloc", "blob", position(appCenter.x, appCenter.y)),
]

var leaf = Data(); leaf.be(UInt32(0)); leaf.be(UInt32(records.count)); records.forEach { leaf.append($0) }
guard leaf.count <= 4096 else { fatalError(".DS_Store trop grand : \(leaf.count) octets") }
var header = Data(); [2, 0, records.count, 1, 4096].forEach { header.be(UInt32($0)) }

// Trois blocs, adresse et taille (puissance de 2) réunies : 0 = table, 1 = en-tête, 2 = feuille.
var table = Data(); table.be(UInt32(3)); table.be(UInt32(0))
[2048 | 11, 32 | 5, 4096 | 12].forEach { table.be(UInt32($0)) }
table.append(Data(count: 4 * 253))
table.be(UInt32(1)); table.append(4); table.append(contentsOf: Array("DSDB".utf8)); table.be(UInt32(1))
// Espaces libres : tout ce que les trois blocs n'occupent pas.
for power in 0..<32 {
    if (6...10).contains(power) || (13...30).contains(power) {
        table.be(UInt32(1)); table.be(UInt32(1) << UInt32(power))
    } else {
        table.be(UInt32(0))
    }
}

var body = Data(count: 8192)
var start = Data("Bud1".utf8); [2048, 2048, 2048].forEach { start.be(UInt32($0)) }
body.replaceSubrange(0..<start.count, with: start)
body.replaceSubrange(32..<(32 + header.count), with: header)
body.replaceSubrange(2048..<(2048 + table.count), with: table)
body.replaceSubrange(4096..<(4096 + leaf.count), with: leaf)
var store = Data(); store.be(UInt32(1)); store.append(body)
try store.write(to: volume.appendingPathComponent(".DS_Store"))
print("Mise en page : \(records.count) réglages, \(leaf.count) octets")
