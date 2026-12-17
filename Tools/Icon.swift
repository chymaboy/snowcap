// Run swift Tools/Icon.swift from the repository root.
import AppKit

let artwork = try Data(contentsOf: URL(fileURLWithPath: "Art/Hat-classic.png"))
guard let hat = NSBitmapImageRep(data: artwork)?.cgImage else {
    fatalError("Missing hat artwork")
}
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func rgba(_ color: Int, _ alpha: CGFloat = 1) -> CGColor {
    func channel(_ shift: Int) -> CGFloat { CGFloat((color >> shift) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: [channel(16), channel(8), channel(0), alpha])!
}
func icon(_ side: Int) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(side)/1024
    context.scaleBy(x: scale, y: scale)
    let square = CGPath(roundedRect: CGRect(x: 100,y: 100,width: 824,height: 824),
                        cornerWidth: 188, cornerHeight: 188, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0,height: -13*scale),blur: 27*scale,color: rgba(0x040f12,0.32))
    context.addPath(square)
    context.setFillColor(rgba(0x063935))
    context.fillPath()
    context.restoreGState()
    context.addPath(square)
    context.clip()
    let sky = CGGradient(colorsSpace: rgb, colors: [rgba(0x11816e),rgba(0x075348),rgba(0x032932)] as CFArray,
                         locations: [0,0.54,1])!
    context.drawLinearGradient(sky,start: CGPoint(x: 285,y: 940),end: CGPoint(x: 709,y: 60),options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    context.addPath(square)
    context.setStrokeColor(rgba(0xd7fff5,0.32))
    context.setLineWidth(4)
    context.strokePath()

    func star(_ x: CGFloat,_ y: CGFloat,_ r: CGFloat) {
        context.saveGState()
        context.translateBy(x: x, y: 1024-y)
        context.scaleBy(x: r*0.79, y: r)
        context.setFillColor(rgba(0xfff9db))
        context.move(to: CGPoint(x:0,y:1))
        for _ in 0..<4 {
            context.addCurve(to: CGPoint(x:1,y:0),control1: CGPoint(x:0.14,y:0.21),control2: CGPoint(x:0.2,y:0.1))
            context.rotate(by: -.pi/2)
        }
        context.fillPath()
        context.restoreGState()
    }
    star(278,305,56)
    star(766,366,33)
    star(639,806,37)
    if side >= 64 {
        for (x,y,r): (CGFloat,CGFloat,CGFloat) in [
            (224,396,7), (364,238,8), (538,188,5), (729,242,11), (845,476,7),
            (164,558,5), (418,813,8), (552,757,5), (810,785,8), (274,850,5)
        ] {
            context.setFillColor(rgba(0xe4fff6,0.79))
            context.fillEllipse(in: CGRect(x:x-r,y:1024-y-r,width:r*2,height:r*2))
        }
    }
    context.setShadow(offset: CGSize(width:0,height:-22*scale), blur:30*scale, color:rgba(0x001320,0.54))
    context.interpolationQuality = .high
    context.translateBy(x:460, y:332)
    context.rotate(by:0.135)
    context.scaleBy(x:0.55, y:0.55)
    context.draw(hat,in:CGRect(x:-750,y:-500,width:1500,height:1440))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using:.png,properties:[:])!
}
// Each modern ICNS chunk contains a PNG and an inclusive big-endian size.
func chunk(_ code: String, _ contents: Data) -> Data {
    var length = UInt32(contents.count + 8).bigEndian
    return Data(code.utf8) + withUnsafeBytes(of: &length) { Data($0) } + contents
}
var body = Data()
for (points, normal, retina) in [(16,"icp4","ic11"), (32,"icp5","ic12"), (128,"ic07","ic13"),
                                 (256,"ic08","ic14"), (512,"ic09","ic10")] {
    body.append(chunk(normal,icon(points)))
    body.append(chunk(retina,icon(points * 2)))
}
try chunk("icns",body).write(to:URL(fileURLWithPath:"AppIcon.icns"), options: .atomic)
