import AppKit

// Превращает присланную картинку в мастер-значок: убирает белый фон
// (заливкой от краёв, чтобы не тронуть белые детали внутри рисунка),
// обрезает поля и вписывает в квадрат 1024×1024.

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: IconFromImage <картинка> <куда.png>")
    exit(1)
}

guard let image = NSImage(contentsOfFile: args[1]) else {
    print("не удалось открыть \(args[1])")
    exit(2)
}
var rect = CGRect(origin: .zero, size: image.size)
guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
    print("нет растрового изображения")
    exit(3)
}

let w = cg.width, h = cg.height
let bytesPerRow = w * 4
var pixels = [UInt8](repeating: 0, count: w * h * 4)
let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: &pixels, width: w, height: h,
                          bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                          space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(4) }
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

// Проверка «это фон»: светлый и сероватый (включая мягкую тень).
func isBackground(_ i: Int) -> Bool {
    let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
    let mx = max(r, g, b), mn = min(r, g, b)
    return mn >= 170 && mx - mn <= 22
}

// Заливка от всех краёв.
var stack = [(Int, Int)]()
stack.reserveCapacity(w * h)
var visited = [Bool](repeating: false, count: w * h)

func push(_ x: Int, _ y: Int) {
    guard x >= 0, y >= 0, x < w, y < h else { return }
    let idx = y * w + x
    guard !visited[idx] else { return }
    guard isBackground(idx * 4) else { return }
    visited[idx] = true
    stack.append((x, y))
}

for x in 0..<w { push(x, 0); push(x, h - 1) }
for y in 0..<h { push(0, y); push(w - 1, y) }

while let (x, y) = stack.popLast() {
    let idx = (y * w + x) * 4
    pixels[idx] = 0; pixels[idx + 1] = 0; pixels[idx + 2] = 0; pixels[idx + 3] = 0
    push(x - 1, y); push(x + 1, y); push(x, y - 1); push(x, y + 1)
}

// Границы непрозрачного.
var minX = w, minY = h, maxX = -1, maxY = -1
for y in 0..<h {
    for x in 0..<w {
        let a = pixels[(y * w + x) * 4 + 3]
        if a > 8 {
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
    }
}
guard maxX >= minX, maxY >= minY else { print("пустое изображение"); exit(5) }

let cropW = maxX - minX + 1
let cropH = maxY - minY + 1

// Собираем очищенный CGImage и обрезаем.
let data = Data(pixels)
guard let provider = CGDataProvider(data: data as CFData),
      let clean = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                          bytesPerRow: bytesPerRow, space: space,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                          provider: provider, decode: nil, shouldInterpolate: true,
                          intent: .defaultIntent),
      let cropped = clean.cropping(to: CGRect(x: minX, y: minY, width: cropW, height: cropH)) else {
    print("не удалось подготовить изображение")
    exit(6)
}

// Вписываем в квадрат 1024×1024 по центру.
let canvas = 1024
guard let outCTX = CGContext(data: nil, width: canvas, height: canvas,
                             bitsPerComponent: 8, bytesPerRow: canvas * 4,
                             space: space,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(7) }
outCTX.interpolationQuality = .high
let scale = CGFloat(1024) / CGFloat(max(cropW, cropH))
let dw = CGFloat(cropW) * scale
let dh = CGFloat(cropH) * scale
outCTX.draw(cropped, in: CGRect(x: (1024 - dw) / 2, y: (1024 - dh) / 2, width: dw, height: dh))

guard let outImage = outCTX.makeImage() else { exit(8) }
let rep = NSBitmapImageRep(cgImage: outImage)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(9) }
try png.write(to: URL(fileURLWithPath: args[2]))
print("ok: \(args[2])  (исходник \(w)×\(h), обрезано до \(cropW)×\(cropH))")
