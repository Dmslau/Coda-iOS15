import CoreGraphics
import Foundation

/// Small CPU-only image helpers that replace CoreImage for artwork softening.
///
/// Creating a `CIContext` aborts on iOS 15 runtimes whose CoreImage renderer
/// stack is incomplete, so every blur/average here is done with plain
/// CoreGraphics drawing plus an integer box blur (three passes ≈ Gaussian).
enum SoftwareImage {
    /// Draws `image` into an 8-bit RGBA (premultiplied last) byte buffer of the given size.
    static func rgbaBytes(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Separable box blur with clamped edges, approximated to a Gaussian by `passes` runs.
    /// `pixels` holds RGBA8 premultiplied pixels of `width` × `height`.
    static func boxBlur(_ pixels: inout [UInt8], width: Int, height: Int, radius: Int, passes: Int = 3) {
        guard radius > 0, width > 0, height > 0, passes > 0 else { return }
        var scratch = [UInt8](repeating: 0, count: pixels.count)
        for _ in 0..<passes {
            blurHorizontal(&pixels, &scratch, width: width, height: height, radius: radius)
            blurVertical(&scratch, &pixels, width: width, height: height, radius: radius)
        }
    }

    private static func blurHorizontal(_ source: inout [UInt8], _ destination: inout [UInt8],
                                       width: Int, height: Int, radius: Int) {
        let window = radius * 2 + 1
        for y in 0..<height {
            let rowBase = y * width * 4
            for channel in 0..<4 {
                var sum = 0
                for offset in -radius...radius {
                    let x = min(max(offset, 0), width - 1)
                    sum += Int(source[rowBase + x * 4 + channel])
                }
                for x in 0..<width {
                    destination[rowBase + x * 4 + channel] = UInt8(sum / window)
                    let leaving = min(max(x - radius, 0), width - 1)
                    let entering = min(max(x + radius + 1, 0), width - 1)
                    sum += Int(source[rowBase + entering * 4 + channel])
                    sum -= Int(source[rowBase + leaving * 4 + channel])
                }
            }
        }
    }

    private static func blurVertical(_ source: inout [UInt8], _ destination: inout [UInt8],
                                     width: Int, height: Int, radius: Int) {
        let window = radius * 2 + 1
        let rowBytes = width * 4
        for x in 0..<width {
            for channel in 0..<4 {
                let column = x * 4 + channel
                var sum = 0
                for offset in -radius...radius {
                    let y = min(max(offset, 0), height - 1)
                    sum += Int(source[y * rowBytes + column])
                }
                for y in 0..<height {
                    destination[y * rowBytes + column] = UInt8(sum / window)
                    let leaving = min(max(y - radius, 0), height - 1)
                    let entering = min(max(y + radius + 1, 0), height - 1)
                    sum += Int(source[entering * rowBytes + column])
                    sum -= Int(source[leaving * rowBytes + column])
                }
            }
        }
    }

    /// Draws `image` scaled so its longest side is at most `maxPixelSize`, then blurs it.
    static func softenedPixels(of image: CGImage, maxPixelSize: Int, blurRadius: Int)
        -> (pixels: [UInt8], width: Int, height: Int)? {
        let longest = max(image.width, image.height)
        guard longest > 0, maxPixelSize > 0 else { return nil }
        let scale = longest > maxPixelSize ? Double(maxPixelSize) / Double(longest) : 1
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard var pixels = rgbaBytes(of: image, width: width, height: height) else { return nil }
        if blurRadius > 0 { boxBlur(&pixels, width: width, height: height, radius: blurRadius) }
        return (pixels, width, height)
    }

    /// Wraps an RGBA8 (premultiplied last) byte buffer as a `CGImage`.
    static func cgImage(rgba pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, pixels.count >= width * height * 4,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}