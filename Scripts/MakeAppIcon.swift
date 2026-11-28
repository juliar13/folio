import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

private let canvasSize = CGFloat(1024)

private enum IconError: LocalizedError {
    case missingOutput
    case renderFailed(Int)
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .missingOutput: "出力先の .icns ファイルを指定してください。"
        case .renderFailed(let pixels): "\(pixels) px のアイコンを描画できませんでした。"
        case .writeFailed: "アイコンファイルを書き込めませんでした。"
        }
    }
}

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: alpha
    )
}

private func drawBackground(in context: CGContext, colorSpace: CGColorSpace) {
    let frame = CGRect(x: 96, y: 96, width: 832, height: 832)
    let shape = CGPath(roundedRect: frame, cornerWidth: 186, cornerHeight: 186, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -11), blur: 29, color: color(0x102619, alpha: 0.36))
    context.setFillColor(color(0x183f33))
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()

    if let gradient = CGGradient(colorsSpace: colorSpace, colors: [
        color(0x36634c), color(0x183f33),
    ] as CFArray, locations: [0, 1]) {
        context.saveGState()
        context.addPath(shape)
        context.clip()
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: frame.minX, y: frame.maxY),
            end: CGPoint(x: frame.maxX, y: frame.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()
    }

    context.addPath(shape)
    context.setStrokeColor(color(0xaec8ab, alpha: 0.23))
    context.setLineWidth(3)
    context.strokePath()
}

private func drawPage(in context: CGContext, fill: CGColor, showRules: Bool) {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 501, y: 577))
    path.addCurve(
        to: CGPoint(x: 291, y: 634),
        control1: CGPoint(x: 437, y: 629),
        control2: CGPoint(x: 356, y: 653)
    )
    path.addQuadCurve(to: CGPoint(x: 272, y: 610), control: CGPoint(x: 272, y: 629))
    path.addLine(to: CGPoint(x: 272, y: 434))
    path.addQuadCurve(to: CGPoint(x: 291, y: 416), control: CGPoint(x: 272, y: 415))
    path.addCurve(
        to: CGPoint(x: 501, y: 359),
        control1: CGPoint(x: 364, y: 425),
        control2: CGPoint(x: 444, y: 398)
    )
    path.closeSubpath()

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -13), blur: 23, color: color(0x09251c, alpha: 0.5))
    context.addPath(path)
    context.setFillColor(fill)
    context.fillPath()
    context.restoreGState()

    guard showRules else { return }
    context.setStrokeColor(color(0x89866b, alpha: 0.52))
    context.setLineWidth(9)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: 321, y: 569))
    context.addQuadCurve(to: CGPoint(x: 438, y: 544), control: CGPoint(x: 382, y: 570))
    context.move(to: CGPoint(x: 321, y: 530))
    context.addQuadCurve(to: CGPoint(x: 414, y: 514), control: CGPoint(x: 367, y: 531))
    context.strokePath()
}

private func renderIcon(pixels: Int) throws -> CGImage {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { throw IconError.renderFailed(pixels) }

    let scale = CGFloat(pixels) / canvasSize
    context.scaleBy(x: scale, y: scale)
    drawBackground(in: context, colorSpace: colorSpace)
    drawPage(in: context, fill: color(0xfff4dc), showRules: pixels >= 64)

    context.translateBy(x: canvasSize, y: 0)
    context.scaleBy(x: -1, y: 1)
    drawPage(in: context, fill: color(0xf3e7ca), showRules: pixels >= 64)

    guard let image = context.makeImage() else { throw IconError.renderFailed(pixels) }
    return image
}

do {
    guard CommandLine.arguments.count == 2 else { throw IconError.missingOutput }
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    let sizes = [16, 32, 128, 256, 512]
    let scales = [1, 2]
    guard let destination = CGImageDestinationCreateWithURL(
        output as CFURL, UTType.icns.identifier as CFString, sizes.count * scales.count, nil
    ) else { throw IconError.writeFailed }

    for size in sizes {
        for scale in scales {
            let image = try renderIcon(pixels: size * scale)
            let properties = [
                kCGImagePropertyDPIWidth as String: 72 * scale,
                kCGImagePropertyDPIHeight as String: 72 * scale,
            ]
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(destination) else { throw IconError.writeFailed }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
