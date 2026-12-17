// Draw an original calibration dial. If ring.json is present, add the paired date fonts.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

func stop(_ reason: String) -> Never {
  FileHandle.standardError.write(Data((reason + "\n").utf8))
  exit(1)
}
guard CommandLine.arguments.count == 2 else { stop("swift demo.swift ASSET_DIRECTORY") }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fs = FileManager.default
try fs.createDirectory(at: root, withIntermediateDirectories: true)
func target(_ name: String) -> URL { root.appendingPathComponent(name) }
for f in ["Plate.png", "Hour.png", "Minute.png", "Sweep.png", "face.json"] {
  guard !fs.fileExists(atPath: target(f).path) else { stop("Refusing to overwrite " + f) }
}
typealias Obj = [String: Any]
var points = [[String: Double]]()
var layers: [Obj] = [["type": "image", "file": "Plate.png"]]
if fs.fileExists(atPath: target("ring.json").path) {
  let data = try Data(contentsOf: target("ring.json"))
  guard let ring = try JSONSerialization.jsonObject(with: data) as? Obj,
    let labels = ring["points"] as? [[String: Double]], labels.count == 31,
    let pointers = ring["layers"] as? [Obj]
  else { stop("Invalid ring.json") }
  points = labels
  for var p in pointers {
    p["color"] = "#FA6346FF"
    layers.append(p)
  }
}
let space = CGColorSpaceCreateDeviceRGB()
let height: Double = 960.0 * 242 / 199
func ink(_ tone: Int) -> CGColor {
  let rgb = [16, 8, 0].map { CGFloat((tone >> $0) & 255) / 255 }
  return CGColor(colorSpace: space, components: rgb + [1])!
}
let pale = ink(0xFFF2D7)
let gold = ink(0xE6B576)
let shade = ink(0x925729)
let ice = ink(0xDBE8E6)
func paint(_ name: String, _ draw: (CGContext) -> Void) {
  let c = CGContext(
    data: nil, width: 1000, height: 1216, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.translateBy(x: 500, y: 608)
  c.scaleBy(x: 1000.0 / 960, y: -1216.0 / height)
  draw(c)
  let out = CGImageDestinationCreateWithURL(
    target(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(out, c.makeImage()!, nil)
  if !CGImageDestinationFinalize(out) { stop("PNG export failed") }
}
func text(
  _ c: CGContext, _ str: String, _ size: Double, _ x: Double, _ y: Double, _ color: CGColor,
  _ rotation: Double = 0
) {
  c.saveGState()
  c.translateBy(x: x, y: y)
  c.rotate(by: rotation)
  c.scaleBy(x: 1, y: -1)
  let attrs: [NSAttributedString.Key: Any] = [
    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
      "HelveticaNeue-Medium" as CFString, size, nil),
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
  ]
  let line = CTLineCreateWithAttributedString(NSAttributedString(string: str, attributes: attrs))
  let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
  c.textMatrix = .identity
  c.textPosition = CGPoint(x: -b.midX, y: -b.midY)
  CTLineDraw(line, c)
  c.restoreGState()
}
func distance(_ a: Double, _ inset: Double) -> Double {
  let x = 480 - inset
  let y = height / 2 - inset
  let r = 212 - inset
  let u = abs(sin(a))
  let v = abs(cos(a))
  let h = x - r
  let k = y - r
  let t = min(x / max(u, 1e-8), y / max(v, 1e-8))
  if u * t <= h || v * t <= k { return t }
  return h * u + k * v + sqrt(max(0, r * r - pow(h * v - k * u, 2)))
}
paint("Plate") { c in
  let gradient = CGGradient(
    colorsSpace: space, colors: [ink(0x20454E), ink(0x102734), ink(0x07131D)] as CFArray,
    locations: [0, 0.55, 1])!
  c.drawLinearGradient(
    gradient, start: CGPoint(x: -325, y: -560), end: CGPoint(x: 310, y: 540),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  let d: Double = points.isEmpty ? 25 : 71
  c.setStrokeColor(ink(0xA99570))
  c.setLineWidth(2.4)
  c.addPath(
    CGPath(
      roundedRect: CGRect(
        x: -480 + d, y: -height / 2 + d, width: 960 - 2 * d, height: height - 2 * d),
      cornerWidth: 212 - d, cornerHeight: 212 - d, transform: nil))
  c.strokePath()
  for p in points {
    text(c, String(Int(p["day"]!)), 36, p["x"]!, p["y"]!, ice, p["rotation"]!)
  }
  for i in 0..<60 {
    let a = Double(i) * Double.pi / 30
    let t = distance(a, d + 14)
    let major = i % 5 == 0
    c.saveGState()
    c.rotate(by: a)
    c.setFillColor(major ? gold : ice)
    if i == 0 {
      for x in [-19, 5] { c.fill(CGRect(x: Double(x), y: -t, width: 14, height: 77)) }
    } else {
      let w: Double = major ? 18 : 4
      c.fill(CGRect(x: -w / 2, y: -t, width: w, height: major ? 66 : 18))
      if major {
        c.setFillColor(pale)
        c.fill(CGRect(x: -w / 2, y: -t, width: 5, height: 66))
      }
    }
    c.restoreGState()
  }
  text(c, "M E R I D I A N", 36, 0, -227, pale)
  text(c, points.isEmpty ? "S W E E P" : "C A L E N D A R", 24, 0, 238, gold)
}
func facet(_ c: CGContext, _ pts: [CGPoint], _ color: CGColor) {
  c.beginPath()
  c.addLines(between: pts)
  c.closePath()
  c.setFillColor(color)
  c.fillPath()
}
for (name, kind, l, w) in [
  ("Hour", "twelveHours", 271.0, 28.0), ("Minute", "minute", 381.0, 17.0),
  ("Sweep", "seconds", 398.0, 4.5),
] {
  paint(name) { c in
    let sweep = name == "Sweep"
    let hi = sweep ? ice : pale
    let low = sweep ? ice : gold
    let tip = CGPoint(x: 0, y: -l)
    let tail = CGPoint(x: 0, y: sweep ? 105 : 42)
    for side in [-1.0, 1.0] {
      facet(
        c, [tip, CGPoint(x: side * w * 0.48, y: -l + 40), CGPoint(x: w * side, y: 4), tail],
        side < 0 ? hi : low)
    }
    if sweep {
      c.setFillColor(ice)
      c.fillEllipse(in: CGRect(x: -10, y: 68, width: 20, height: 20))
      for (r, tone) in [(24.0, shade), (21.0, pale), (15.0, gold), (8.0, ink(0x0D2430))] {
        c.setFillColor(tone)
        c.fillEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
      }
    }
  }
  layers.append(["file": name + ".png", "kind": kind, "type": "hand", "shadow": true])
}
let spec: Obj = ["name": "Meridian", "layers": layers]
try JSONSerialization.data(withJSONObject: spec, options: [.prettyPrinted, .sortedKeys]).write(
  to: target("face.json"), options: .withoutOverwriting)
