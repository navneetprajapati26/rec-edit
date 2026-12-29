// Draws every app icon and favicon from the letters in the wordmark SVG.
// Run from the repository root: xcrun swift tool/make_icons.swift
import AppKit

let orange = "#FF5F20"
let dark = "#1A1B1D"

let wordmark = try String(contentsOfFile: "assets/logo/Logo_for_dark.svg", encoding: .utf8)
let pathData = wordmark.components(separatedBy: " d=\"")[1].components(separatedBy: "\"")[0]
// The first four subpaths are R (two), E and C; the rest spell "edit".
let rec = pathData.components(separatedBy: "M").filter { !$0.isEmpty }.prefix(4)
  .map { "M" + $0 }.joined()

/// Orange circle, `diameter` wide on a 1024 canvas, with REC where the wordmark has it:
/// low and to the right.
func mark(_ diameter: Double) -> String {
  let offset = (1024 - diameter) / 2
  return """
    <g transform="translate(\(offset) \(offset)) scale(\(diameter / 4000))">
      <circle cx="2000" cy="2000" r="2000" fill="\(orange)"/>
      <path d="\(rec)" fill="#FFFFFF"/>
    </g>
    """
}

func svg(_ body: String) -> String {
  """
  <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  \(body)
  </svg>

  """
}

func background(_ attributes: String) -> String { "<rect \(attributes) fill=\"\(dark)\"/>" }
let fullBleed = background("width=\"1024\" height=\"1024\"")

// Circle only: favicons and legacy Android launchers.
let circle = svg(mark(1024))
// macOS: rounded tile on Apple's 824-point grid, so the system adds no grey plate.
let tile = svg(background("x=\"100\" y=\"100\" width=\"824\" height=\"824\" rx=\"185\"") + mark(640))
// Full-bleed square: iOS applies its own mask.
let square = svg(fullBleed + mark(800))
// Maskable web icon: the circle stays inside the 80% safe zone.
let maskable = svg(fullBleed + mark(704))
// Android adaptive foreground: inside the 66 of 108 dp safe zone.
let foreground = svg(mark(610))

func write(_ source: String, _ size: Int, _ path: String) throws {
  guard let image = NSImage(data: Data(source.utf8)),
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)
  else { fatalError("Cannot draw \(path)") }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
  NSGraphicsContext.restoreGraphicsState()
  try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

try circle.write(toFile: "assets/logo/icon.svg", atomically: true, encoding: .utf8)
try tile.write(toFile: "assets/logo/app_icon.svg", atomically: true, encoding: .utf8)

let mac = "macos/Runner/Assets.xcassets/AppIcon.appiconset"
for size in [16, 32, 64, 128, 256, 512, 1024] {
  try write(tile, size, "\(mac)/app_icon_\(size).png")
}

try write(circle, 64, "web/favicon.png")
try write(circle, 192, "web/icons/Icon-192.png")
try write(circle, 512, "web/icons/Icon-512.png")
try write(maskable, 192, "web/icons/Icon-maskable-192.png")
try write(maskable, 512, "web/icons/Icon-maskable-512.png")
try write(circle, 64, "landing/public/favicon.png")
try write(circle, 192, "landing/public/icon-192.png")

for (density, factor) in [("mdpi", 1.0), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)] {
  let folder = "android/app/src/main/res/mipmap-\(density)"
  try write(circle, Int(48 * factor), "\(folder)/ic_launcher.png")
  try write(foreground, Int(108 * factor), "\(folder)/ic_launcher_foreground.png")
}

let ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for name in try FileManager.default.contentsOfDirectory(atPath: ios) where name.hasSuffix(".png") {
  // Icon-App-<points>x<points>@<scale>x.png
  let parts = name.dropFirst("Icon-App-".count).components(separatedBy: "@")
  let points = Double(parts[0].components(separatedBy: "x")[0])!
  let scale = Double(parts[1].prefix(1))!
  try write(square, Int((points * scale).rounded()), "\(ios)/\(name)")
}
