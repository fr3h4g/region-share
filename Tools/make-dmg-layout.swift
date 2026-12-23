// Gives a mounted, writable disk image its background picture and icon layout.
// Used by build.sh: swift Tools/make-dmg-layout.swift "/Volumes/Region Share"
//
// Finder keeps window layouts in a .DS_Store file. Writing it directly avoids having to
// control Finder, which needs permission and flashes windows on the screen.
import AppKit

let volume = URL(fileURLWithPath: CommandLine.arguments[1])
let windowSize = CGSize(width: 600, height: 400)
let iconY = 205
let icons = [("Applications", 440), ("Region Share.app", 160)]

// MARK: Background

func background(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(windowSize.width * scale), pixelsHigh: Int(windowSize.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = windowSize
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Mid tones, because Finder labels are black or white depending on the system appearance.
    NSGradient(starting: NSColor(srgbRed: 0.47, green: 0.53, blue: 0.66, alpha: 1),
               ending: NSColor(srgbRed: 0.42, green: 0.47, blue: 0.60, alpha: 1))!
        .draw(in: CGRect(origin: .zero, size: windowSize), angle: -90)

    let title = NSAttributedString(string: "Drag Region Share to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.white,
    ])
    title.draw(at: CGPoint(x: (windowSize.width - title.size().width) / 2, y: 330))

    let y = windowSize.height - CGFloat(iconY)
    let arrow = NSBezierPath()
    arrow.lineWidth = 9
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: CGPoint(x: 258, y: y))
    arrow.line(to: CGPoint(x: 342, y: y))
    arrow.move(to: CGPoint(x: 316, y: y + 26))
    arrow.line(to: CGPoint(x: 342, y: y))
    arrow.line(to: CGPoint(x: 316, y: y - 26))
    NSColor.white.setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let folder = volume.appendingPathComponent(".background")
let picture = folder.appendingPathComponent("background.tiff")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try NSBitmapImageRep.representationOfImageReps(in: [background(scale: 1), background(scale: 2)], using: .tiff,
                                               properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: picture)

// MARK: Alias to the background

/// Finder refers to the picture with a classic alias record, which Swift no longer exposes.
func aliasRecord(to path: String) -> Data {
    typealias Handle = UnsafeMutablePointer<UnsafeMutableRawPointer?>
    typealias NewAlias = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>, UInt32, UnsafeMutablePointer<Handle?>, UnsafeMutablePointer<UInt8>?) -> Int32
    typealias AliasSize = @convention(c) (Handle) -> Int
    let library = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW)
    guard let newAlias = dlsym(library, "FSNewAliasFromPath"), let aliasSize = dlsym(library, "GetAliasSize") else {
        fatalError("macOS no longer provides alias records")
    }
    var handle: Handle?
    let status = unsafeBitCast(newAlias, to: NewAlias.self)(nil, path, 0, &handle, nil)
    guard status == 0, let handle, let bytes = handle.pointee else { fatalError("Could not make an alias: \(status)") }
    return Data(bytes: bytes, count: unsafeBitCast(aliasSize, to: AliasSize.self)(handle))
}

// MARK: .DS_Store

extension Data {
    mutating func add(_ value: Int) { Swift.withUnsafeBytes(of: UInt32(value).bigEndian) { append(contentsOf: $0) } }
    mutating func add(_ text: String) { append(text.data(using: .ascii)!) }

    mutating func pad(to size: Int) {
        precondition(count <= size, "Layout data is too large")
        append(Data(count: size - count))
    }
}

func record(_ file: String, _ key: String, _ type: String, _ value: Data) -> Data {
    var data = Data()
    data.add(file.utf16.count)
    data.append(file.data(using: .utf16BigEndian)!)
    data.add(key)
    data.add(type)
    if type == "blob" { data.add(value.count) }
    data.append(value)
    return data
}

func plist(_ value: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}

let titleBarHeight: CGFloat = 28
let window = try plist([
    "WindowBounds": "{{200, 200}, {\(Int(windowSize.width)), \(Int(windowSize.height + titleBarHeight))}}",
    "ContainerShowSidebar": false, "ShowSidebar": false, "ShowToolbar": false, "ShowStatusBar": false,
    "ShowPathbar": false, "ShowTabView": false, "PreviewPaneVisibility": false,
])
let iconView = try plist([
    "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": aliasRecord(to: picture.path),
    "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    "iconSize": 112.0, "textSize": 13.0, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
    "arrangeBy": "none", "labelOnBottom": true, "showIconPreview": true, "showItemInfo": false,
    "scrollPositionX": 0.0, "scrollPositionY": 0.0,
])

// Records have to be sorted by file name, then key.
var records = [
    record(".", "bwsp", "blob", window),
    record(".", "icvl", "type", Data("icnv".utf8)),
    record(".", "icvp", "blob", iconView),
    record(".", "vSrn", "long", Data([0, 0, 0, 1])),
]
for (name, x) in icons {
    var position = Data()
    position.add(x)
    position.add(iconY)
    position.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0])
    records.append(record(name, "Iloc", "blob", position))
}

// The file is a small heap of power-of-two blocks. An address is offset | log2(size).
// Block 0 is the block table, block 1 describes the tree, block 2 is its only node.
var node = Data()
node.add(0)
node.add(records.count)
records.forEach { node.append($0) }
node.pad(to: 4096)

var tree = Data()
for value in [2, 0, records.count, 1, 4096] { tree.add(value) }
tree.pad(to: 32)

var table = Data()
table.add(3)
table.add(0)
for address in [2048 | 11, 32 | 5, 4096 | 12] { table.add(address) }
table.pad(to: 8 + 256 * 4)
table.add(1)
table.append(4)
table.add("DSDB")
table.add(1)
for power in 0..<32 {
    // Everything not used by the blocks above is free.
    let isFree = (6...10).contains(power) || (13...30).contains(power)
    table.add(isFree ? 1 : 0)
    if isFree { table.add(1 << power) }
}
table.pad(to: 2048)

var store = Data()
store.add("Bud1")
for value in [2048, 2048, 2048, 0x100C, 0x87, 0x200B, 0] { store.add(value) }
store.append(tree)
store.pad(to: 2048)
store.append(table)
store.append(node)
var file = Data()
file.add(1)
file.append(store)
try file.write(to: volume.appendingPathComponent(".DS_Store"))
