import AppKit

// Icône de l'app iPhone : le pointeur et ses rayons, dessinés à la main (les SF Symbols sont interdits dans une icône).
// swift iOS/Tools/MakeIcon.swift iOS/App/Assets.xcassets/AppIcon.appiconset/icon.png
let size = 1024, s = CGFloat(size)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// Origine en haut à gauche.
context.translateBy(x: 0, y: s)
context.scaleBy(x: 1, y: -1)
let colors = [CGColor(srgbRed: 0.35, green: 0.32, blue: 0.96, alpha: 1), CGColor(srgbRed: 0.95, green: 0.33, blue: 0.55, alpha: 1)]
context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1])!,
                           start: CGPoint(x: s * 0.2, y: 0), end: CGPoint(x: s * 0.8, y: s),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
context.setStrokeColor(.white)
context.setFillColor(.white)
context.setLineCap(.round)
context.setLineJoin(.round)

// Pointeur : la pointe est au centre des rayons.
let tip = CGPoint(x: s * 0.481, y: s * 0.41)
let shape: [(CGFloat, CGFloat)] = [(0, 0), (0, 0.345), (0.082, 0.268), (0.138, 0.392), (0.196, 0.366), (0.141, 0.245), (0.250, 0.238)]
let arrow = CGMutablePath()
arrow.addLines(between: shape.map { CGPoint(x: tip.x + $0.0 * s, y: tip.y + $0.1 * s) })
arrow.closeSubpath()
context.addPath(arrow)
context.setLineWidth(s * 0.034)
context.drawPath(using: .fillStroke)

// Rayons tout autour, sauf du côté du pointeur.
context.setLineWidth(s * 0.046)
for degrees in stride(from: 135.0, through: 360.0, by: 45.0) {
    let angle = degrees * .pi / 180, inner = s * 0.115, outer = s * 0.205
    context.move(to: CGPoint(x: tip.x + cos(angle) * inner, y: tip.y + sin(angle) * inner))
    context.addLine(to: CGPoint(x: tip.x + cos(angle) * outer, y: tip.y + sin(angle) * outer))
}
context.strokePath()

let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
