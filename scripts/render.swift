import CoreGraphics
import CoreText
// Offline renderer for a trusted, full-screen Clockology archive. CoreGraphics uses +Y up.
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(1)
}
let month = args.count == 6 && args.last == "--month"
guard (3...5).contains(args.count) || (args.count == 6 && month) else {
  fail("swift render.swift FACE.clock2 NEW_DIR [yyyy-MM-dd HH:mm:ss] [locale] [--month]")
}
let localeID = args.count >= 5 ? args[4] : "zh_CN"
struct ImageInfo: Decodable { let imageData: Data }
struct FontInfo: Decodable {
  let fontName: String
  let ptSize: Double
  let casingType: String
}
struct DateInfo: Decodable { let customFormat: String }
struct HandInfo: Decodable {
  let kind: String
  let clockwiseRotation: Bool
}
struct Layer: Decodable {
  let type: String
  let customLayerName: String
  let isShadowEnabled: Bool
  let shadowXPosition: Double
  let shadowYPosition: Double
  let shadowColorHex: String
  let shadowRadius: Double
  let xPos: Double
  let yPos: Double
  let width: Double
  let height: Double
  let colorHex: String
  let imageLayerSetting: ImageInfo
  let textLayerSetting: FontInfo
  let dateLayerSetting: DateInfo
  let handLayerSetting: HandInfo
}
struct Group: Decodable { let layerSettings: [Layer] }
struct Face: Decodable { let complicationSettings: [Group] }
let zone = TimeZone(secondsFromGMT: 8 * 3600)!
var cal = Calendar(identifier: .gregorian)
cal.timeZone = zone
func formatter(_ format: String, _ locale: String = "en_US") -> DateFormatter {
  let f = DateFormatter()
  f.calendar = cal
  f.locale = Locale(identifier: locale)
  f.timeZone = zone
  f.dateFormat = format
  return f
}
let timestamp = formatter("yyyy-MM-dd HH:mm:ss", "en_US_POSIX")
func asColor(_ s: String) -> CGColor {
  guard s.count == 9, let n = UInt64(s.dropFirst(), radix: 16) else { fail("Expected #RRGGBBAA") }
  let v = [24, 16, 8, 0].map { CGFloat((n >> $0) & 255) / 255 }
  return CGColor(red: v[0], green: v[1], blue: v[2], alpha: v[3])
}
struct Item {
  let info: Layer
  var image: CGImage?
  var font: CTFont?
  var fmt: DateFormatter?
  init(_ l: Layer) {
    info = l
    let data = l.imageLayerSetting.imageData as CFData
    if l.type == "date" {
      guard let provider = CGDataProvider(data: data), let cg = CGFont(provider) else {
        fail("Invalid font in " + l.customLayerName)
      }
      font = CTFontCreateWithGraphicsFont(cg, l.textLayerSetting.ptSize, nil, nil)
      guard (CTFontCopyPostScriptName(font!) as String) == l.textLayerSetting.fontName else {
        fail("Wrong PostScript name in " + l.customLayerName)
      }
      fmt = formatter(l.dateLayerSetting.customFormat, localeID)
    } else {
      guard let src = CGImageSourceCreateWithData(data, nil),
        let bitmap = CGImageSourceCreateImageAtIndex(src, 0, nil)
      else { fail("Cannot render " + l.customLayerName) }
      image = bitmap
    }
  }
  func value(_ date: Date) -> String {
    let text = fmt!.string(from: date)
    return info.textLayerSetting.casingType == "uppercase" ? text.uppercased() : text
  }
  func shape(_ value: String) -> CTLine {
    let attributes: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font!,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): asColor(info.colorHex),
    ]
    return CTLineCreateWithAttributedString(
      NSAttributedString(string: value, attributes: attributes))
  }
  func glyph(_ value: String) -> String {
    let line = shape(value)
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    guard runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return "multi(" + value + ")" }
    var gid = CGGlyph(0)
    CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &gid)
    return (CTFontCopyNameForGlyph(font!, gid) as String?) ?? "?"
  }
  func paint(_ ctx: CGContext, _ d: Date) {
    ctx.saveGState()
    ctx.translateBy(x: info.xPos, y: -info.yPos)
    if info.isShadowEnabled {
      let k = ctx.ctm.a
      ctx.setShadow(
        offset: CGSize(width: k * info.shadowXPosition, height: -k * info.shadowYPosition),
        blur: k * info.shadowRadius, color: asColor(info.shadowColorHex))
    }
    if let im = image {
      if info.type == "hand" {
        let parts = cal.dateComponents([.hour, .minute, .second], from: d)
        let time = Double(parts.hour! * 3600 + parts.minute! * 60 + parts.second!)
        let period = [
          "twelveHours": 43200.0, "minute": 3600.0, "seconds": 60.0, "twentyFourhours": 86400.0,
        ][info.handLayerSetting.kind]!
        ctx.rotate(
          by: (info.handLayerSetting.clockwiseRotation ? -1.0 : 1.0) * time * 2 * Double.pi / period
        )
      }
      ctx.draw(
        im,
        in: CGRect(x: -info.width / 2, y: -info.height / 2, width: info.width, height: info.height))
    } else {
      let str = value(d)
      let line = shape(str)
      let w = CTLineGetTypographicBounds(line, nil, nil, nil)
      let dy = (CTFontGetAscent(font!) - CTFontGetDescent(font!)) / 2
      ctx.textMatrix = .identity
      ctx.textPosition = CGPoint(x: -w / 2, y: -dy)
      CTLineDraw(line, ctx)
    }
    ctx.restoreGState()
  }
}
func render(_ parts: [Item], _ date: String, _ filename: String, _ w: Int = 596, _ h: Int = 726) {
  let d = timestamp.date(from: date)!
  let c = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.interpolationQuality = .high
  let W = CGFloat(w)
  let H = CGFloat(h)
  c.addPath(
    CGPath(
      roundedRect: CGRect(x: 0, y: 0, width: W, height: H), cornerWidth: W * 0.218,
      cornerHeight: W * 0.218, transform: nil))
  c.clip()
  c.setFillColor(gray: 0, alpha: 1)
  c.fill(CGRect(x: 0, y: 0, width: W, height: H))
  c.translateBy(x: W / 2, y: H / 2)
  let k = max(W / 199, H / 242)
  c.scaleBy(x: k, y: k)
  for layer in parts { layer.paint(c, d) }
  let url = URL(fileURLWithPath: filename + ".png") as CFURL
  let png = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(png, c.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(png))
}
func decode(_ file: String) throws -> [Item] {
  let package = try Data(contentsOf: URL(fileURLWithPath: file))
  let dict =
    try NSKeyedUnarchiver.unarchivedObject(
      ofClasses: [NSDictionary.self, NSData.self, NSString.self], from: package) as! [String: Data]
  let obj = try JSONDecoder().decode(Face.self, from: dict["faceSettingsData"]!)
  let cfg = try JSONDecoder().decode(SettingsFile.self, from: dict["faceSettingsData"]!)
  guard cfg.schemaVersion == 6, cfg.complicationSettings.count == 7,
    cfg.complicationSettings[0].layerSettings.allSatisfy({ !$0.isHidden && $0.alpha == 1 })
  else { fail("Outside this renderer’s full-screen subset") }
  let parts = obj.complicationSettings[0].layerSettings.map(Item.init)
  guard !parts.isEmpty else { fail("Empty face") }
  return parts
}
enum Movement: String, Decodable { case seconds, minute, twelveHours, twentyFourhours }
struct Config: Decodable { let kind: Movement }
struct SafeLayer: Decodable {
  let uid: UUID
  let handLayerSetting: Config
  let isHidden: Bool
  let alpha: Double
}
struct Settings: Decodable {
  let id: UUID
  let date: Date
  let layerSettings: [SafeLayer]
}
struct SettingsFile: Decodable {
  let complicationSettings: [Settings]
  let id: UUID
  let schemaVersion: Int
}
func bytes(_ path: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: path)) }
func thumbnail(_ bytes: Data) -> Data {
  let im = CGImageSourceCreateImageAtIndex(
    CGImageSourceCreateWithData(bytes as CFData, nil)!, 0, nil)!
  precondition(im.width == 597 && im.height == 726)
  let c = CGContext(
    data: nil, width: 669, height: 798, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.draw(im, in: CGRect(x: 36, y: 36, width: 597, height: 726))
  let png = NSMutableData()
  let dst = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dst, c.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(dst))
  return png as Data
}
let when = args.count >= 4 ? args[3] : "2027-01-11 10:08:00"
guard let instant = timestamp.date(from: when) else { fail("Invalid date") }
let dest = URL(fileURLWithPath: args[2], isDirectory: true)
guard !FileManager.default.fileExists(atPath: dest.path) else { fail("Use a new output directory") }
let face = try decode(args[1])
try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
func target(_ name: String) -> String { dest.appendingPathComponent(name).path }
for layer in face where layer.info.type == "date" {
  let label = layer.value(instant)
  print(layer.info.customLayerName, label, layer.glyph(label))
}
for (name, w, h) in [
  ("41mm", 352, 430), ("45mm", 396, 484), ("detail", 792, 968), ("gallery", 597, 726),
] {
  render(face, when, target(name), w, h)
}
try thumbnail(bytes(target("gallery.png"))).write(to: dest.appendingPathComponent("thumbnail.png"))
if month {
  let current = cal.component(.day, from: instant)
  for day in cal.range(of: .day, in: .month, for: instant)! {
    guard let d = cal.date(byAdding: .day, value: day - current, to: instant) else {
      fail("Cannot calculate day")
    }
    let key = String(format: "day-%02d", day)
    let glyphs = face.filter { $0.info.type == "date" }.map { $0.glyph($0.value(d)) }
    print(key, glyphs.joined(separator: " "))
    render(face, timestamp.string(from: d), target(key), 396, 484)
  }
}
