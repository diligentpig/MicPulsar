import AppKit

// Lay the approved plate onto the 824 pt macOS icon grid. Use only the
// interior of the tile, leaving the white presentation canvas outside it.
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let image = NSBitmapImageRep(data: try Data(contentsOf: url))!.cgImage!
precondition(image.width == 1254 && image.height == 1254)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                    bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
ctx.setShouldAntialias(true)
let radius: CGFloat = 310
let half: CGFloat = 517
ctx.translateBy(x: 512, y: 512)
ctx.scaleBy(x: 412 / half, y: 412 / half)
let silhouette = CGMutablePath()
for i in 0..<4 {
    let transform = CGAffineTransform(rotationAngle: CGFloat(i) * .pi / 2)
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: half - x, y: half - y).applying(transform)
    }
    if i == 0 { silhouette.move(to: pt(0,radius)) }
    else { silhouette.addLine(to: pt(0,radius)) }
    silhouette.addCurve(to: pt(83,83), control1: pt(0,211), control2: pt(24,142))
    silhouette.addCurve(to: pt(radius,0), control1: pt(142,24), control2: pt(211,0))
}
silhouette.closeSubpath()
ctx.setShadow(offset: CGSize(width:0,height:-8), blur: 18, color: NSColor.black.withAlphaComponent(0.22).cgColor)
ctx.addPath(silhouette)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.setShadow(offset:.zero,blur:0,color:nil)
ctx.addPath(silhouette)
ctx.clip()
ctx.draw(image, in:CGRect(x:-622,y:-622,width:1254,height:1254))
let rep = NSBitmapImageRep(cgImage:ctx.makeImage()!)
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
