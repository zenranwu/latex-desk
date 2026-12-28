import Cocoa

// LaTeX Desk stationery. All geometry uses a 1024-unit artboard, top-left origin.
// Shapes, materials, and optical corrections are defined at each output size.
private typealias P = CGPoint
private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
private func color(_ value: Int, _ alpha: CGFloat = 1) -> CGColor {
  let components = [
    CGFloat((value >> 16) & 255) / 255, CGFloat((value >> 8) & 255) / 255,
    CGFloat(value & 255) / 255, alpha,
  ]
  return CGColor(colorSpace: rgb, components: components)!
}

private func shape(_ description: String) -> CGPath {
  let path = CGMutablePath()
  var words = description.split(whereSeparator: { $0.isWhitespace }).makeIterator()
  func point() -> P { P(x: Int(words.next()!)!, y: Int(words.next()!)!) }
  while let command = words.next() {
    switch command {
    case "M": path.move(to: point())
    case "L": path.addLine(to: point())
    case "C":
      let a = point()
      let b = point()
      path.addCurve(to: point(), control1: a, control2: b)
    case "Z": path.closeSubpath()
    default: fatalError("Invalid drawing command")
    }
  }
  return path
}

private func drawIcon(_ c: CGContext, pixels: Int) {
  let miniature = pixels <= 32
  let details = pixels >= 96
  func fill(_ path: CGPath, _ ink: CGColor) {
    c.addPath(path)
    c.setFillColor(ink)
    c.fillPath()
  }
  func line(_ path: CGPath, _ width: CGFloat, _ ink: CGColor) {
    c.addPath(path)
    c.setLineWidth(width)
    c.setStrokeColor(ink)
    c.strokePath()
  }
  func wash(_ path: CGPath, _ from: P, _ to: P, _ stops: [(CGFloat, CGColor)]) {
    let blend = CGGradient(
      colorsSpace: rgb, colors: stops.map { $0.1 } as CFArray,
      locations: stops.map { $0.0 })!
    c.saveGState()
    c.addPath(path)
    c.clip()
    c.drawLinearGradient(
      blend, start: from, end: to,
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()
  }
  func shadow(
    _ path: CGPath, _ ink: CGColor, _ fall: CGFloat, _ softness: CGFloat, _ shade: CGColor
  ) {
    c.saveGState()
    let scale = abs(c.ctm.d)
    c.setShadow(
      offset: CGSize(width: 0, height: -fall * scale), blur: softness * scale, color: shade)
    fill(path, ink)
    c.restoreGState()
  }
  c.setLineCap(.round)
  c.setLineJoin(.round)

  // Continuous corners and thin lower edge of the white stationery.
  let sheet = shape(
    """
    M 388 100 L 636 100
    C 737 100 784 100 834 131 C 860 147 877 164 893 190
    C 924 240 924 287 924 388 L 924 636
    C 924 737 924 784 893 834 C 877 860 860 877 834 893
    C 784 924 737 924 636 924 L 388 924
    C 287 924 240 924 190 893 C 164 877 147 860 131 834
    C 100 784 100 737 100 636 L 100 388
    C 100 287 100 240 131 190 C 147 164 164 147 190 131
    C 240 100 287 100 388 100 Z
    """)
  shadow(sheet, color(0xDEDFE3), 15, 28, color(0x0A1B33, 0.21))
  shadow(sheet, color(0xDFE2E9), 3, 6, color(0x071332, 0.13))
  wash(
    sheet, P(x: 500, y: 740), P(x: 500, y: 924),
    [
      (0, color(0xF0F2F7)), (0.91, color(0xD6DCE5)), (1, color(0xBBC4D0)),
    ])
  c.saveGState()
  c.translateBy(x: 0, y: 1)
  c.scaleBy(x: 1, y: 0.99)
  wash(
    sheet, P(x: 450, y: 131), P(x: 515, y: 913),
    [
      (0, color(0xFFFFFF)), (0.53, color(0xFDFEFF)), (1, color(0xF0F4FA)),
    ])
  line(sheet, 1.6, color(0x647086, 0.13))
  c.restoreGState()

  // Custom slab serifs and a dropped capital E, as in the TeX wordmark.
  let t = shape(
    """
    M 0 0 L 118 0 L 120 36 L 112 36
    C 109 14 102 9 81 9 L 73 9 L 73 107 C 73 116 76 117 93 117
    L 93 126 L 25 126 L 25 117 C 42 117 45 116 45 107 L 45 9 L 37 9
    C 16 9 9 14 6 36 L -2 36 Z
    """)
  let e = shape(
    """
    M 0 0 L 103 0 L 107 37 L 99 37 C 94 14 88 9 66 9
    L 52 9 C 44 9 44 10 44 17 L 44 57 L 56 57
    C 70 57 73 54 73 37 L 81 37 L 81 86 L 73 86
    C 73 69 70 66 56 66 L 44 66 L 44 109 C 44 116 45 117 53 117
    L 68 117 C 91 117 98 110 104 83 L 111 83 L 106 126
    L 0 126 L 0 117 C 15 117 17 116 17 109 L 17 17 C 17 10 15 9 0 9 Z
    """)
  let x = shape(
    """
    M 0 0 L 68 0 L 68 9 C 52 9 51 12 56 19 L 76 48 L 96 21
    C 102 13 99 9 87 9 L 87 0 L 134 0 L 134 9
    C 122 9 116 12 108 22 L 82 57 L 118 108
    C 124 116 128 117 139 117 L 139 126 L 70 126 L 70 117
    C 85 117 88 115 83 108 L 58 72 L 32 107 C 27 114 31 117 43 117
    L 43 126 L -5 126 L -5 117 C 6 117 12 114 20 104 L 52 63 L 19 17
    C 14 10 11 9 0 9 Z
    """)
  let mark = CGMutablePath()
  mark.addPath(t)
  mark.addPath(e, transform: CGAffineTransform(translationX: 88, y: 44))
  mark.addPath(x, transform: CGAffineTransform(translationX: 214, y: 0))
  c.saveGState()
  let ink = color(0x163367)
  if miniature {
    // Align the small lettering with the 32 px grid. Thin serifs would
    // disappear or join the next letter at menu and list sizes.
    c.scaleBy(x: 32, y: 32)
    fill(shape("M 6 6 L 9 6 L 9 7 L 8 7 L 8 10 L 7 10 L 7 7 L 6 7 Z"), ink)
    fill(
      shape(
        "M 9 8 L 12 8 L 12 9 L 10 9 L 10 10 L 12 10 L 12 11 L 10 11 L 10 12 L 12 12 L 12 13 L 9 13 Z"
      ), ink)
    c.setLineCap(.butt)
    line(shape("M 13 6 L 16 10 M 16 6 L 13 10"), 1.15, ink)
  } else {
    c.translateBy(x: details ? 205 : 192, y: 215)
    c.scaleBy(x: details ? 0.89 : 0.95, y: 0.96)
    fill(mark, ink)
    if !details { line(mark, 4, ink) }
  }
  c.restoreGState()

  c.translateBy(x: 14, y: 12)
  // One stroke at the point of contact.
  let baseline = shape(
    """
    M 237 784 C 318 780 535 774 763 772
    C 784 772 784 804 763 804 C 512 804 290 801 237 793 Z
    """)
  wash(
    baseline, P(x: 238, y: 784), P(x: 769, y: 784),
    [
      (0, color(0x063ABA)), (0.38, color(0x076DFF)), (1, color(0x2899FF)),
    ])

  // Draw the pen in a horizontal local coordinate system with its point at the origin.
  c.saveGState()
  c.translateBy(x: 237, y: 787)
  c.rotate(by: -CGFloat.pi / 4)
  if miniature { c.scaleBy(x: 1, y: 1.17) }
  let nib = shape(
    """
    M -3 0 C 35 -14 85 -54 115 -86 L 205 -53 L 205 53 L 115 86
    C 85 54 35 14 -3 0 Z
    """)
  let grip = shape(
    """
    M 182 -57 C 228 -56 320 -75 420 -75 L 420 75
    C 320 75 228 56 182 57 Z
    """)
  let cap = shape(
    """
    M 407 -85 L 460 -85 C 667 -85 807 -63 807 0
    C 807 63 667 85 460 85 L 407 85 Z
    """)
  let outline = CGMutablePath()
  for path in [nib, grip, cap] { outline.addPath(path) }
  c.saveGState()
  let scale = CGFloat(pixels * (pixels < 256 ? 4 : 1)) / 1024
  c.setShadow(
    offset: CGSize(width: 18 * scale, height: -27 * scale), blur: 35 * scale,
    color: color(0x09275B, 0.28))
  fill(outline, color(0x144EBD))
  c.setShadow(
    offset: CGSize(width: 3 * scale, height: -6 * scale), blur: 7 * scale,
    color: color(0x0A2864, 0.25))
  fill(outline, color(0x154FBD))
  c.restoreGState()

  func metal(_ path: CGPath, _ width: CGFloat) {
    wash(
      path, P(x: 0, y: -width), P(x: 0, y: width),
      [
        (0, color(0x707F9B)), (0.055, color(0xEBF4FF)), (0.13, color(0x999EAC)),
        (0.33, color(0xFFFFFF)), (0.45, color(0xF2F6FF)), (0.62, color(0x939CAE)),
        (0.79, color(0x656E84)), (0.94, color(0xEDF5FF)), (1, color(0x7C879E)),
      ])
  }
  func lacquer(_ path: CGPath, _ width: CGFloat) {
    wash(
      path, P(x: 0, y: -width), P(x: 0, y: width),
      [
        (0, color(0x064CC5)), (0.04, color(0x1B80F9)), (0.20, color(0x2396FF)),
        (0.36, color(0x1A86FF)), (0.56, color(0x0064F5)), (0.78, color(0x0044D0)),
        (0.93, color(0x0632A0)), (1, color(0x2767D2)),
      ])
    line(path, 1.8, color(0x063398, 0.36))
  }

  // Two facets and a slit define the fountain pen nib.
  wash(
    nib, P(x: 94, y: -80), P(x: 119, y: 76),
    [
      (0, color(0x1A52D2)), (0.22, color(0x48BCFF)), (0.50, color(0x147BFA)),
      (0.84, color(0x023CB7)),
      (1, color(0x06256C)),
    ])
  let lower = shape("M -3 0 L 204 0 L 204 53 L 115 86 C 85 54 35 14 -3 0 Z")
  wash(
    lower, P(x: 54, y: 63), P(x: 155, y: -21),
    [
      (0, color(0x032274)), (0.65, color(0x0641C6)), (1, color(0x0F55C4)),
    ])
  if details {
    line(shape("M 8 -4 C 45 -20 86 -56 116 -84 L 174 -63"), 3, color(0xB1EDFF, 0.68))
    line(shape("M 85 -24 L 121 -62 L 162 -46 M 85 24 L 121 62 L 162 46"), 3, color(0xD3F9FF, 0.56))
    line(shape("M 13 5 C 51 25 89 54 116 84 L 175 62"), 2, color(0x4788E8))
  }
  let hole = CGPath(ellipseIn: CGRect(x: 92, y: -14, width: 28, height: 28), transform: nil)
  line(hole, 4, color(0x73CFFF, 0.8))
  fill(hole, color(0x001952))
  line(shape("M 0 0 L 106 0"), miniature ? 10 : 5, color(0x031F57))
  fill(
    CGPath(ellipseIn: CGRect(x: -5, y: -6, width: 13, height: 12), transform: nil), color(0x09276C))

  lacquer(grip, 75)
  wash(
    grip, P(x: 190, y: 0), P(x: 410, y: 0),
    [
      (0, color(0x042087, 0.38)), (0.35, color(0x0D3D94, 0)), (0.86, color(0x0D3D94, 0)),
      (1, color(0x021654, 0.6)),
    ])
  let reflection = shape(
    """
    M 208 -33 C 260 -37 350 -52 406 -50 L 407 -24
    C 336 -24 243 -13 208 -14 Z
    """)
  wash(
    reflection, P(x: 315, y: -45), P(x: 318, y: -21),
    [
      (0, color(0xBDEEFF, 0.06)), (0.3, color(0xBDEEFF, 0.36)), (1, color(0xBDEEFF, 0)),
    ])
  func ring(_ x: Int, _ length: Int, _ half: Int) {
    let rect = CGPath(
      roundedRect: CGRect(x: x, y: -half, width: length, height: half * 2),
      cornerWidth: 4, cornerHeight: 4, transform: nil)
    metal(rect, CGFloat(half))
    line(rect, 1.2, color(0x1C3561, 0.58))
  }
  ring(176, 20, 65)
  ring(375, 39, 77)
  if details {
    line(shape("M 383 -76 L 383 76"), 2, color(0x37557D, 0.5))
    line(shape("M 388 -76 L 388 76"), 3, color(0xFFFFFF, 0.57))
  }

  lacquer(cap, 85)
  wash(
    cap, P(x: 465, y: 50), P(x: 792, y: -5),
    [
      (0, color(0x2F94F9, 0)), (0.70, color(0x37AFFF, 0.32)), (1, color(0x84DFFF, 0.60)),
    ])
  let shine = shape(
    """
    M 417 -56 C 619 -56 745 -55 781 -17 C 745 -32 613 -29 417 -23 Z
    """)
  wash(
    shine, P(x: 538, y: -56), P(x: 537, y: -22),
    [
      (0, color(0xCDEFFF, 0.03)), (0.21, color(0xB5EFFF, 0.46)), (1, color(0xAEF0FF, 0.02)),
    ])
  if details {
    line(shape("M 416 -80 C 621 -81 759 -70 793 -22"), 3, color(0x86E7FF, 0.62))
    line(shape("M 423 79 C 663 77 773 52 794 20"), 3, color(0x1494FF, 0.44))
    line(shape("M 410 -79 L 410 81"), 3, color(0x64C1FF, 0.54))
  }
  c.restoreGState()
}

private func artwork(_ pixels: Int) -> Data {
  let factor = pixels < 256 ? 4 : 1
  let side = pixels * factor
  func canvas(_ n: Int) -> CGContext {
    CGContext(
      data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  }
  let drawing = canvas(side)
  drawing.translateBy(x: 0, y: CGFloat(side))
  drawing.scaleBy(x: CGFloat(side) / 1024, y: -CGFloat(side) / 1024)
  drawIcon(drawing, pixels: pixels)
  let small = canvas(pixels)
  small.interpolationQuality = .high
  small.draw(drawing.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
  return NSBitmapImageRep(cgImage: small.makeImage()!).representation(using: .png, properties: [:])!
}

let target = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
var cache = [Int: Data]()
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    if cache[pixels] == nil { cache[pixels] = artwork(pixels) }
    let suffix = scale == 2 ? "@2x" : ""
    try cache[pixels]!.write(to: target.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
  }
}
