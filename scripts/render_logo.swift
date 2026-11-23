import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

func renderMoonlightLogo(width: Int, height: Int) -> [UInt8] {
    let cs = CGColorSpaceCreateDeviceRGB()
    let bytesPerRow = width * 4
    var buf = [UInt8](repeating: 0, count: height * bytesPerRow)

    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: bytesPerRow, space: cs, bitmapInfo: bitmapInfo) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)
    ctx.setAllowsFontSubpixelPositioning(true)
    ctx.setShouldSubpixelPositionFonts(true)

    let W = CGFloat(width)
    let H = CGFloat(height)

    // Pure #000000 background
    ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

    // Proportions matching official Moonlight Game Streaming lockup
    let cx = W * 0.5
    let circleCy = H * 0.575
    let radius = H * 0.108
    let spokeWidth = radius * 0.092

    // 1) Pure white solid circle
    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    ctx.fillEllipse(in: CGRect(x: cx - radius, y: circleCy - radius, width: radius * 2, height: radius * 2))

    // 2) Exact 4 intersecting black spokes (8 equal wedges)
    ctx.setStrokeColor(red: 0, green: 0, blue: 0, alpha: 1)
    ctx.setLineWidth(spokeWidth)
    ctx.setLineCap(.butt)
    for deg in [0.0, 45.0, 90.0, 135.0] {
        let rad = CGFloat(deg * .pi / 180.0)
        let ext = radius + spokeWidth
        let dx = cos(rad) * ext
        let dy = sin(rad) * ext
        ctx.move(to: CGPoint(x: cx - dx, y: circleCy - dy))
        ctx.addLine(to: CGPoint(x: cx + dx, y: circleCy + dy))
        ctx.strokePath()
    }

    func makeLine(_ text: String, fontName: String, size: CGFloat, gray: CGFloat, tracking: CGFloat) -> (CTLine, CGRect) {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let color = CGColor(colorSpace: cs, components: [gray, gray, gray, 1.0])!
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        return (line, bounds)
    }

    // 3) Measure "Moonlight" width, then auto-fit "Game Streaming" to the EXACT same optical width!
    let titleSize = H * 0.050
    let (titleLine, titleBounds) = makeLine("Moonlight", fontName: "HelveticaNeue-Light",
                                            size: titleSize, gray: 0.96, tracking: titleSize * 0.01)
    let targetW = titleBounds.width

    // Binary search exact subtitle font size so "Game Streaming" matches "Moonlight" width to 0.1px
    var lo = H * 0.015
    var hi = H * 0.045
    var bestSize = H * 0.028
    for _ in 0..<24 {
        let mid = (lo + hi) * 0.5
        let (_, b) = makeLine("Game Streaming", fontName: "HelveticaNeue-Light",
                              size: mid, gray: 0.78, tracking: mid * 0.01)
        if b.width < targetW {
            lo = mid
        } else {
            hi = mid
        }
        bestSize = mid
    }
    let (subLine, subBounds) = makeLine("Game Streaming", fontName: "HelveticaNeue-Light",
                                        size: bestSize, gray: 0.78, tracking: bestSize * 0.01)

    // Draw both centered with identical left/right alignment
    ctx.textPosition = CGPoint(x: cx - titleBounds.width / 2.0 - titleBounds.origin.x,
                               y: circleCy - radius - H * 0.070)
    CTLineDraw(titleLine, ctx)

    ctx.textPosition = CGPoint(x: cx - subBounds.width / 2.0 - subBounds.origin.x,
                               y: circleCy - radius - H * 0.118)
    CTLineDraw(subLine, ctx)

    return buf
}

func savePNG(buf: [UInt8], width: Int, height: Int, path: String) {
    let cs = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    var copy = buf
    guard let ctx = CGContext(data: &copy, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: width * 4, space: cs, bitmapInfo: bitmapInfo),
          let img = ctx.makeImage() else { return }
    let url = URL(fileURLWithPath: path) as CFURL
    guard let dst = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dst, img, nil)
    CGImageDestinationFinalize(dst)
}

// 1) Native 4K
let buf4k = renderMoonlightLogo(width: 3840, height: 2160)
savePNG(buf: buf4k, width: 3840, height: 2160, path: "/Users/zhenpenglu/.gemini/antigravity/brain/5f741964-9c42-46f7-957c-abfb47a7a992/moonlight_vector_4k_aligned.png")

let bx: UInt32 = 1120, by: UInt32 = 580, bw: UInt32 = 1600, bh: UInt32 = 1000
var ml4k = Data()
ml4k.append(contentsOf: "ML4K".utf8)
for v in [bx, by, bw, bh] {
    var le = v.littleEndian
    ml4k.append(Data(bytes: &le, count: 4))
}
for y in Int(by)..<Int(by + bh) {
    let off = (y * 3840 + Int(bx)) * 4
    ml4k.append(contentsOf: buf4k[off..<(off + Int(bw) * 4)])
}
try! ml4k.write(to: URL(fileURLWithPath: "/Users/zhenpenglu/.gemini/antigravity/brain/5f741964-9c42-46f7-957c-abfb47a7a992/scratch/moonlight_logo_4k.bgra"))

// 2) Native 1080p 16-bit RGB565 BMP
let buf1080 = renderMoonlightLogo(width: 1920, height: 1080)
let w = 1920, h = 1080
let pixSize = UInt32(w * h * 2)
let hdrSize: UInt32 = 66
var bmp = Data()
bmp.append(contentsOf: "BM".utf8)
func appendLE<T: FixedWidthInteger>(_ v: T) {
    var le = v.littleEndian
    bmp.append(Data(bytes: &le, count: MemoryLayout<T>.size))
}
appendLE(hdrSize + pixSize)
appendLE(UInt16(0)); appendLE(UInt16(0))
appendLE(hdrSize)
appendLE(UInt32(40))
appendLE(Int32(w)); appendLE(Int32(h))
appendLE(UInt16(1)); appendLE(UInt16(16))
appendLE(UInt32(3))
appendLE(pixSize)
appendLE(Int32(2835)); appendLE(Int32(2835))
appendLE(UInt32(0)); appendLE(UInt32(0))
appendLE(UInt32(0x0000F800)); appendLE(UInt32(0x000007E0)); appendLE(UInt32(0x0000001F))

var pixels = [UInt8](repeating: 0, count: Int(pixSize))
for y in 0..<h {
    let sy = h - 1 - y
    let srcRow = sy * w * 4
    let dstRow = y * w * 2
    for x in 0..<w {
        let b = UInt16(buf1080[srcRow + x*4])
        let g = UInt16(buf1080[srcRow + x*4 + 1])
        let r = UInt16(buf1080[srcRow + x*4 + 2])
        let rgb565 = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
        pixels[dstRow + x*2] = UInt8(rgb565 & 0xFF)
        pixels[dstRow + x*2 + 1] = UInt8(rgb565 >> 8)
    }
}
bmp.append(contentsOf: pixels)
try! bmp.write(to: URL(fileURLWithPath: "/Users/zhenpenglu/.gemini/antigravity/brain/5f741964-9c42-46f7-957c-abfb47a7a992/scratch/moonlight_vector_1080p_16bit.bmp"))
print("Rendered equal-width aligned 4K & 1080p vector logos!")
