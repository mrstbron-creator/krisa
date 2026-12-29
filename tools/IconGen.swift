import AppKit

// Значок «Крыса»: злая крыса, чёрно-белая.
// Рисуется кодом, без внешних ассетов: так значок воспроизводим и его легко править.

func makeIcon(size: CGFloat, out: String) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let s = size / 1024.0
    ctx.cgContext.scaleBy(x: s, y: s)
    drawIcon(ctx.cgContext)
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: out))
}

func drawIcon(_ cg: CGContext) {
    let ink = NSColor(calibratedWhite: 0.05, alpha: 1)
    let paper = NSColor(calibratedWhite: 0.97, alpha: 1)
    let mid = NSColor(calibratedWhite: 0.35, alpha: 1)

    // --- Подложка ---
    let bg = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 1024, height: 1024),
                          xRadius: 232, yRadius: 232)
    NSGradient(starting: NSColor(calibratedWhite: 0.20, alpha: 1),
               ending: NSColor(calibratedWhite: 0.03, alpha: 1))!.draw(in: bg, angle: -90)
    paper.withAlphaComponent(0.10).setStroke()
    bg.lineWidth = 6
    bg.stroke()

    // --- Хвост: уходит назад и вверх ---
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: 688, y: 300))
    tail.curve(to: NSPoint(x: 852, y: 556),
               controlPoint1: NSPoint(x: 800, y: 306),
               controlPoint2: NSPoint(x: 872, y: 408))
    tail.curve(to: NSPoint(x: 786, y: 742),
               controlPoint1: NSPoint(x: 838, y: 652),
               controlPoint2: NSPoint(x: 828, y: 706))
    tail.lineWidth = 34
    tail.lineCapStyle = .round
    paper.setStroke()
    tail.stroke()

    // --- Тело: стоит вертикально, чуть наклонено ---
    let body = NSBezierPath()
    body.move(to: NSPoint(x: 486, y: 622))
    body.curve(to: NSPoint(x: 404, y: 340),
               controlPoint1: NSPoint(x: 432, y: 566),
               controlPoint2: NSPoint(x: 398, y: 444))
    body.curve(to: NSPoint(x: 566, y: 178),
               controlPoint1: NSPoint(x: 410, y: 244),
               controlPoint2: NSPoint(x: 468, y: 178))
    body.curve(to: NSPoint(x: 728, y: 340),
               controlPoint1: NSPoint(x: 664, y: 178),
               controlPoint2: NSPoint(x: 722, y: 244))
    body.curve(to: NSPoint(x: 646, y: 622),
               controlPoint1: NSPoint(x: 734, y: 444),
               controlPoint2: NSPoint(x: 702, y: 566))
    body.close()
    paper.setFill()
    body.fill()

    // --- Задние лапы ---
    drawEllipse(cx: 486, cy: 190, w: 158, h: 62, angle: -6, color: paper)
    drawEllipse(cx: 652, cy: 184, w: 140, h: 56, angle: 4, color: paper)

    // --- Голова: вытянутая морда влево ---
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 560, y: 866))                       // макушка
    head.curve(to: NSPoint(x: 636, y: 724),
               controlPoint1: NSPoint(x: 640, y: 856),
               controlPoint2: NSPoint(x: 660, y: 786))
    head.curve(to: NSPoint(x: 560, y: 646),
               controlPoint1: NSPoint(x: 630, y: 668),
               controlPoint2: NSPoint(x: 604, y: 650))
    head.curve(to: NSPoint(x: 392, y: 640),
               controlPoint1: NSPoint(x: 500, y: 640),
               controlPoint2: NSPoint(x: 424, y: 632))
    head.curve(to: NSPoint(x: 300, y: 690),                  // кончик носа
               controlPoint1: NSPoint(x: 350, y: 648),
               controlPoint2: NSPoint(x: 318, y: 668))
    head.curve(to: NSPoint(x: 372, y: 800),
               controlPoint1: NSPoint(x: 288, y: 726),
               controlPoint2: NSPoint(x: 314, y: 786))
    head.curve(to: NSPoint(x: 560, y: 866),
               controlPoint1: NSPoint(x: 440, y: 820),
               controlPoint2: NSPoint(x: 486, y: 862))
    head.close()
    paper.setFill()
    head.fill()

    // --- Ухо ---
    drawEllipse(cx: 616, cy: 838, w: 172, h: 172, angle: 0, color: paper)
    drawEllipse(cx: 620, cy: 832, w: 66, h: 66, angle: 0, color: ink)

    // --- Нос ---
    drawEllipse(cx: 306, cy: 688, w: 34, h: 30, angle: 0, color: ink)

    // --- Злая бровь и глаз ---
    let brow = NSBezierPath()
    brow.move(to: NSPoint(x: 368, y: 792))
    brow.line(to: NSPoint(x: 512, y: 828))
    brow.line(to: NSPoint(x: 512, y: 796))
    brow.line(to: NSPoint(x: 372, y: 766))
    brow.close()
    ink.setFill()
    brow.fill()

    drawEllipse(cx: 430, cy: 742, w: 104, h: 46, angle: -18, color: ink)

    // --- Резцы под мордой ---
    paper.setFill()
    for x in [300.0, 338.0] {
        NSBezierPath(roundedRect: NSRect(x: x, y: 566, width: 30, height: 86),
                     xRadius: 8, yRadius: 8).fill()
    }

    // --- Передние лапы: подняты перед грудью, с тёмным контуром ---
    paper.setFill()
    for (sx, sy, ex, ey) in [(520.0, 592.0, 398.0, 624.0), (526.0, 528.0, 410.0, 562.0)] {
        let arm = NSBezierPath()
        arm.move(to: NSPoint(x: sx, y: sy))
        arm.curve(to: NSPoint(x: ex, y: ey),
                  controlPoint1: NSPoint(x: (sx + ex) / 2, y: sy + 10),
                  controlPoint2: NSPoint(x: (sx + ex) / 2, y: ey + 8))
        arm.lineCapStyle = .round

        ink.setStroke()
        arm.lineWidth = 40
        arm.stroke()

        paper.setStroke()
        arm.lineWidth = 28
        arm.stroke()

        drawEllipse(cx: ex, cy: ey, w: 50, h: 50, angle: 0, color: ink)
        drawEllipse(cx: ex, cy: ey, w: 38, h: 38, angle: 0, color: paper)
    }

    _ = mid
}

func drawEllipse(cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat, angle: CGFloat, color: NSColor) {
    let path = NSBezierPath(ovalIn: NSRect(x: -w / 2, y: -h / 2, width: w, height: h))
    let transform = NSAffineTransform()
    transform.translateX(by: cx, yBy: cy)
    transform.rotate(byDegrees: angle)
    path.transform(using: transform as AffineTransform)
    color.setFill()
    path.fill()
}

// CLI: IconGen <размер> <куда.png>
let args = CommandLine.arguments
if args.count >= 3, let size = Double(args[1]) {
    makeIcon(size: CGFloat(size), out: args[2])
    print("ok \(args[2])")
}
