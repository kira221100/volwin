import AppKit
import SwiftUI

enum IconColorExtractor {
    private static let fallbackLight = Color(red: 0.34, green: 0.44, blue: 0.50)
    private static let fallbackDark = Color(red: 0.48, green: 0.58, blue: 0.64)

    /// Samples an app icon into a 16×16 RGBA buffer and returns a calm,
    /// eye-friendly accent color tuned for the current color scheme.
    static func extractAccent(from image: NSImage, isDark: Bool) -> Color {
        let size = 16
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: size * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return isDark ? fallbackDark : fallbackLight
        }

        var rect = CGRect(x: 0, y: 0, width: size, height: size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            return isDark ? fallbackDark : fallbackLight
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: rect)

        guard let data = ctx.data else {
            return isDark ? fallbackDark : fallbackLight
        }

        let ptr = data.bindMemory(to: UInt8.self, capacity: size * size * 4)

        var bestScore: Double = 0
        var bestHue: CGFloat = 0.52
        var bestSat: CGFloat = 0.50
        var found = false

        for i in stride(from: 0, to: size * size * 4, by: 4) {
            let a = CGFloat(ptr[i + 3]) / 255.0
            if a < 0.55 { continue }

            // Un-premultiply safely
            let r = min(1, CGFloat(ptr[i]) / 255.0 / a)
            let g = min(1, CGFloat(ptr[i + 1]) / 255.0 / a)
            let b = min(1, CGFloat(ptr[i + 2]) / 255.0 / a)

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let brightness = maxC
            let saturation = maxC > 0 ? delta / maxC : 0

            // Skip near-black, near-white, and desaturated grays.
            if brightness < 0.14 || brightness > 0.96 || saturation < 0.20 {
                continue
            }

            var hue: CGFloat = 0
            if delta > 0.0001 {
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
                } else if maxC == g {
                    hue = ((b - r) / delta) + 2
                } else {
                    hue = ((r - g) / delta) + 4
                }
                hue /= 6
                if hue < 0 { hue += 1 }
            }

            // Favor rich mid-tone colors.
            let midToneWeight = 1.0 - abs(Double(brightness) - 0.58)
            let score = Double(saturation) * (0.65 + midToneWeight)
            if score > bestScore {
                bestScore = score
                bestHue = hue
                bestSat = saturation
                found = true
            }
        }

        guard found else {
            return isDark ? fallbackDark : fallbackLight
        }

        let clampedSat = min(0.36, max(0.22, bestSat * 0.65))
        let clampedBright: CGFloat = isDark ? 0.66 : 0.48
        return Color(hue: Double(bestHue), saturation: Double(clampedSat), brightness: Double(clampedBright))
    }
}
