import CoreImage

struct VideoLayout {
  let canvas = CGRect(x: 0, y: 0, width: 1920, height: 1080)
  let screen = CGRect(x: 6, y: 8, width: 1632, height: 1064)
  let camera = CGRect(x: 1646, y: 810, width: 262, height: 262)
  let radius: CGFloat = 32
  let background = CIColor(red: 13/255, green: 23/255, blue: 33/255, alpha: 1,
                           colorSpace: VideoLayout.space)!
  static let space = CGColorSpace(name: CGColorSpace.itur_709)!

  func coreImageRect(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: canvas.height - rect.maxY, width: rect.width, height: rect.height)
  }

  func placement(_ size: CGSize, in box: CGRect, fill: Bool) -> CGRect {
    let x = box.width / size.width
    let y = box.height / size.height
    let scale = fill ? max(x, y) : min(x, y)
    let width = size.width * scale
    let height = size.height * scale
    return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
  }
}
