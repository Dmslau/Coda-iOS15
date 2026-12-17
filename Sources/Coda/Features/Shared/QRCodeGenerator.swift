import CoreGraphics
import Foundation

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Self-contained QR Code encoder (byte mode, error correction level M,
/// versions 1–15) rasterized with CoreGraphics only.
///
/// CoreImage (`CIFilter.qrCodeGenerator()` + `CIContext`) is deliberately not
/// used: creating a `CIContext` aborts on iOS 15 runtimes whose CoreImage
/// renderer stack is incomplete, and QR rendering does not need any of it.
enum QRCodeGenerator {
    /// Reed-Solomon block layout for error correction level M, indexed by version.
    private struct BlockSpec {
        let group1Blocks: Int
        let group1Data: Int
        let group2Blocks: Int
        let group2Data: Int
        let ecPerBlock: Int
        let totalCodewords: Int
    }

    private static let specs: [BlockSpec] = [
        BlockSpec(group1Blocks: 0, group1Data: 0, group2Blocks: 0, group2Data: 0, ecPerBlock: 0, totalCodewords: 0),
        BlockSpec(group1Blocks: 1, group1Data: 16, group2Blocks: 0, group2Data: 0, ecPerBlock: 10, totalCodewords: 26),
        BlockSpec(group1Blocks: 1, group1Data: 28, group2Blocks: 0, group2Data: 0, ecPerBlock: 16, totalCodewords: 44),
        BlockSpec(group1Blocks: 1, group1Data: 44, group2Blocks: 0, group2Data: 0, ecPerBlock: 26, totalCodewords: 70),
        BlockSpec(group1Blocks: 2, group1Data: 32, group2Blocks: 0, group2Data: 0, ecPerBlock: 18, totalCodewords: 100),
        BlockSpec(group1Blocks: 2, group1Data: 43, group2Blocks: 0, group2Data: 0, ecPerBlock: 24, totalCodewords: 134),
        BlockSpec(group1Blocks: 4, group1Data: 27, group2Blocks: 0, group2Data: 0, ecPerBlock: 16, totalCodewords: 172),
        BlockSpec(group1Blocks: 4, group1Data: 31, group2Blocks: 0, group2Data: 0, ecPerBlock: 18, totalCodewords: 196),
        BlockSpec(group1Blocks: 2, group1Data: 38, group2Blocks: 2, group2Data: 39, ecPerBlock: 22, totalCodewords: 242),
        BlockSpec(group1Blocks: 3, group1Data: 36, group2Blocks: 2, group2Data: 37, ecPerBlock: 22, totalCodewords: 292),
        BlockSpec(group1Blocks: 4, group1Data: 43, group2Blocks: 1, group2Data: 44, ecPerBlock: 26, totalCodewords: 346),
        BlockSpec(group1Blocks: 1, group1Data: 50, group2Blocks: 4, group2Data: 51, ecPerBlock: 30, totalCodewords: 404),
        BlockSpec(group1Blocks: 6, group1Data: 36, group2Blocks: 2, group2Data: 37, ecPerBlock: 22, totalCodewords: 466),
        BlockSpec(group1Blocks: 8, group1Data: 37, group2Blocks: 1, group2Data: 38, ecPerBlock: 22, totalCodewords: 532),
        BlockSpec(group1Blocks: 4, group1Data: 40, group2Blocks: 5, group2Data: 41, ecPerBlock: 24, totalCodewords: 581),
        BlockSpec(group1Blocks: 5, group1Data: 41, group2Blocks: 5, group2Data: 42, ecPerBlock: 24, totalCodewords: 655),
    ]

    /// Row/column coordinates of the alignment pattern centres, indexed by version.
    private static let alignmentPatternPositions: [[Int]] = [
        [], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34],
        [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50],
        [6, 30, 54], [6, 32, 58], [6, 34, 62], [6, 26, 46, 66],
        [6, 26, 48, 70],
    ]

    /// Renders `string` as a QR code image with a `quietZone`-module white border.
    static func image(from string: String, moduleSize: Int = 12, quietZone: Int = 4) -> PlatformImage? {
        guard let modules = matrix(for: string),
              let cgImage = cgImage(from: modules, moduleSize: moduleSize, quietZone: quietZone) else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #else
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }

    /// QR module matrix (`true` = dark); `nil` when the payload exceeds version 15.
    static func matrix(for text: String) -> [[Bool]]? {
        let data = Array(text.utf8)
        var version = 0
        for candidate in 1...15 {
            let spec = specs[candidate]
            let dataCodewords = spec.group1Blocks * spec.group1Data + spec.group2Blocks * spec.group2Data
            let countBits = candidate <= 9 ? 8 : 16
            if 4 + countBits + data.count * 8 <= dataCodewords * 8 {
                version = candidate
                break
            }
        }
        guard version > 0 else { return nil }
        let size = 17 + version * 4
        var grid = [[Bool]](repeating: [Bool](repeating: false, count: size), count: size)
        var isFunction = grid

        func setFunction(_ x: Int, _ y: Int, _ dark: Bool) {
            grid[y][x] = dark
            isFunction[y][x] = true
        }

        // Timing patterns.
        for i in 0..<size {
            setFunction(6, i, i % 2 == 0)
            setFunction(i, 6, i % 2 == 0)
        }

        // Finder patterns with their white separators.
        func drawFinder(centerX: Int, centerY: Int) {
            for dy in -4...4 {
                for dx in -4...4 {
                    let x = centerX + dx
                    let y = centerY + dy
                    guard x >= 0, x < size, y >= 0, y < size else { continue }
                    let d = max(abs(dx), abs(dy))
                    setFunction(x, y, d != 2 && d != 4)
                }
            }
        }
        drawFinder(centerX: 3, centerY: 3)
        drawFinder(centerX: size - 4, centerY: 3)
        drawFinder(centerX: 3, centerY: size - 4)

        // Alignment patterns (skipping the three finder corners).
        let positions = alignmentPatternPositions[version]
        let alignmentCount = positions.count
        for i in 0..<alignmentCount {
            for j in 0..<alignmentCount {
                if (i == 0 && j == 0) || (i == 0 && j == alignmentCount - 1)
                    || (i == alignmentCount - 1 && j == 0) { continue }
                for dy in -2...2 {
                    for dx in -2...2 {
                        setFunction(positions[i] + dx, positions[j] + dy, max(abs(dx), abs(dy)) != 1)
                    }
                }
            }
        }

        // Format information (error correction level M = 0b00).
        func formatBits(mask: Int) -> Int {
            let payload = mask
            var remainder = payload
            for _ in 0..<10 {
                remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537)
            }
            return ((payload << 10) | remainder) ^ 0x5412
        }
        var formatPlacements: [(x: Int, y: Int, bit: Int)] = []
        for i in 0..<6 { formatPlacements.append((8, i, i)) }
        formatPlacements.append((8, 7, 6))
        formatPlacements.append((8, 8, 7))
        formatPlacements.append((7, 8, 8))
        for i in 9..<15 { formatPlacements.append((14 - i, 8, i)) }
        for i in 0..<8 { formatPlacements.append((size - 1 - i, 8, i)) }
        for i in 8..<15 { formatPlacements.append((8, size - 15 + i, i)) }

        func writeFormatBits(_ mask: Int, markReserved: Bool) {
            let bits = formatBits(mask: mask)
            for placement in formatPlacements {
                grid[placement.y][placement.x] = ((bits >> placement.bit) & 1) != 0
                if markReserved { isFunction[placement.y][placement.x] = true }
            }
            grid[size - 8][8] = true
            if markReserved { isFunction[size - 8][8] = true }
        }
        // Reserve the format areas (and the fixed dark module) before data placement.
        writeFormatBits(0, markReserved: true)

        // Version information for versions 7 and up.
        if version >= 7 {
            var remainder = version
            for _ in 0..<12 {
                remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25)
            }
            let bits = (version << 12) | remainder
            for i in 0..<18 {
                let dark = ((bits >> i) & 1) != 0
                let a = size - 11 + i % 3
                let b = i / 3
                setFunction(a, b, dark)
                setFunction(b, a, dark)
            }
        }

        // Codewords, placed in the standard two-column zigzag.
        let codewords = makeCodewords(data: data, version: version)
        let dataBitCount = codewords.count * 8
        var bitIndex = 0
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for vert in 0..<size {
                for j in 0..<2 {
                    let x = right - j
                    let upward = ((right + 1) & 2) == 0
                    let y = upward ? size - 1 - vert : vert
                    if !isFunction[y][x] && bitIndex < dataBitCount {
                        let bit = ((codewords[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1) != 0
                        grid[y][x] = bit
                        bitIndex += 1
                    }
                }
            }
            right -= 2
        }

        func maskApplies(_ mask: Int, _ x: Int, _ y: Int) -> Bool {
            switch mask {
            case 0: return (x + y) % 2 == 0
            case 1: return y % 2 == 0
            case 2: return x % 3 == 0
            case 3: return (x + y) % 3 == 0
            case 4: return (y / 2 + x / 3) % 2 == 0
            case 5: return (x * y) % 2 + (x * y) % 3 == 0
            case 6: return ((x * y) % 2 + (x * y) % 3) % 2 == 0
            default: return ((x + y) % 2 + (x * y) % 3) % 2 == 0
            }
        }

        func masked(_ mask: Int) -> [[Bool]] {
            var trial = grid
            for y in 0..<size {
                for x in 0..<size where !isFunction[y][x] && maskApplies(mask, x, y) {
                    trial[y][x].toggle()
                }
            }
            let bits = formatBits(mask: mask)
            for placement in formatPlacements {
                trial[placement.y][placement.x] = ((bits >> placement.bit) & 1) != 0
            }
            trial[size - 8][8] = true
            return trial
        }

        // Pick the mask with the lowest penalty score.
        var bestMask = 0
        var bestScore = Int.max
        for candidate in 0..<8 {
            let score = penaltyScore(masked(candidate))
            if score < bestScore {
                bestScore = score
                bestMask = candidate
            }
        }
        return masked(bestMask)
    }

    // MARK: - Reed-Solomon

    private static func gfMultiply(_ x: Int, _ y: Int) -> Int {
        var z = 0
        var i = 7
        while i >= 0 {
            z = (z << 1) ^ ((z >> 7) * 0x11D)
            z ^= ((y >> i) & 1) * x
            i -= 1
        }
        return z
    }

    private static func rsDivisor(degree: Int) -> [Int] {
        var result = [Int](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root = 1
        for _ in 0..<degree {
            for j in 0..<degree {
                result[j] = gfMultiply(result[j], root)
                if j + 1 < degree { result[j] ^= result[j + 1] }
            }
            root = gfMultiply(root, 0x02)
        }
        return result
    }

    private static func rsRemainder(data: [Int], degree: Int) -> [Int] {
        let divisor = rsDivisor(degree: degree)
        var result = [Int](repeating: 0, count: degree)
        for value in data {
            let factor = value ^ result[0]
            for i in 0..<(degree - 1) { result[i] = result[i + 1] }
            result[degree - 1] = 0
            for i in 0..<degree { result[i] ^= gfMultiply(divisor[i], factor) }
        }
        return result
    }

    // MARK: - Codewords

    private static func makeCodewords(data: [UInt8], version: Int) -> [Int] {
        let spec = specs[version]
        let totalDataCodewords = spec.group1Blocks * spec.group1Data + spec.group2Blocks * spec.group2Data
        var bits: [Bool] = []
        func append(_ value: Int, count: Int) {
            var i = count - 1
            while i >= 0 {
                bits.append(((value >> i) & 1) != 0)
                i -= 1
            }
        }
        append(0b0100, count: 4)                                  // byte mode
        append(data.count, count: version <= 9 ? 8 : 16)          // character count
        for byte in data { append(Int(byte), count: 8) }          // payload
        let capacityBits = totalDataCodewords * 8
        for _ in 0..<4 where bits.count < capacityBits { bits.append(false) }
        while bits.count % 8 != 0 { bits.append(false) }
        let padBytes = [0xEC, 0x11]
        var padIndex = 0
        while bits.count < capacityBits {
            append(padBytes[padIndex & 1], count: 8)
            padIndex += 1
        }
        var codewords: [Int] = []
        var index = 0
        while index < bits.count {
            var value = 0
            for j in 0..<8 { value = (value << 1) | (bits[index + j] ? 1 : 0) }
            codewords.append(value)
            index += 8
        }
        var blocks: [[Int]] = []
        var offset = 0
        for (blockCount, blockSize) in [(spec.group1Blocks, spec.group1Data), (spec.group2Blocks, spec.group2Data)] {
            for _ in 0..<blockCount {
                blocks.append(Array(codewords[offset..<(offset + blockSize)]))
                offset += blockSize
            }
        }
        let eccBlocks = blocks.map { rsRemainder(data: $0, degree: spec.ecPerBlock) }
        var result: [Int] = []
        let maxData = blocks.map(\.count).max() ?? 0
        for i in 0..<maxData {
            for block in blocks where i < block.count { result.append(block[i]) }
        }
        for i in 0..<spec.ecPerBlock {
            for ecc in eccBlocks { result.append(ecc[i]) }
        }
        return result
    }

    // MARK: - Penalty

    private static func penaltyScore(_ modules: [[Bool]]) -> Int {
        let size = modules.count
        var score = 0
        // Rule 1: runs of five or more same-coloured modules.
        for r in 0..<size {
            var run = 1
            for c in 1..<size {
                if modules[r][c] == modules[r][c - 1] {
                    run += 1
                } else {
                    if run >= 5 { score += 3 + (run - 5) }
                    run = 1
                }
            }
            if run >= 5 { score += 3 + (run - 5) }
        }
        for c in 0..<size {
            var run = 1
            for r in 1..<size {
                if modules[r][c] == modules[r - 1][c] {
                    run += 1
                } else {
                    if run >= 5 { score += 3 + (run - 5) }
                    run = 1
                }
            }
            if run >= 5 { score += 3 + (run - 5) }
        }
        // Rule 2: 2×2 blocks of the same colour.
        if size > 1 {
            for r in 0..<(size - 1) {
                for c in 0..<(size - 1) {
                    let value = modules[r][c]
                    if value == modules[r][c + 1] && value == modules[r + 1][c]
                        && value == modules[r + 1][c + 1] { score += 3 }
                }
            }
        }
        // Rule 3: finder-like 1:1:3:1:1 patterns.
        let patternA: [Bool] = [true, false, true, true, true, false, true, false, false, false, false]
        let patternB: [Bool] = [false, false, false, false, true, false, true, true, true, false, true]
        func contains(_ sequence: [Bool], _ pattern: [Bool]) -> Bool {
            guard sequence.count >= 11 else { return false }
            for start in 0...(sequence.count - 11) where sequence[start] == pattern[0] {
                var matched = true
                var k = 1
                while k < 11 {
                    if sequence[start + k] != pattern[k] { matched = false; break }
                    k += 1
                }
                if matched { return true }
            }
            return false
        }
        for r in 0..<size {
            let row = modules[r]
            if contains(row, patternA) || contains(row, patternB) { score += 40 }
        }
        for c in 0..<size {
            let column = (0..<size).map { modules[$0][c] }
            if contains(column, patternA) || contains(column, patternB) { score += 40 }
        }
        // Rule 4: balance of dark and light modules.
        var dark = 0
        for row in modules {
            for module in row where module { dark += 1 }
        }
        let total = size * size
        let balance = abs(dark * 20 - total * 10) / total
        score += balance * 10
        return score
    }

    // MARK: - Rasterization

    private static func cgImage(from modules: [[Bool]], moduleSize: Int, quietZone: Int) -> CGImage? {
        let module = max(1, moduleSize)
        let count = modules.count
        let pixelSize = module * (count + quietZone * 2)
        let bytesPerRow = pixelSize * 4
        var pixels = [UInt8](repeating: 255, count: pixelSize * bytesPerRow)
        for (row, line) in modules.enumerated() {
            for (col, dark) in line.enumerated() where dark {
                let x0 = (col + quietZone) * module
                let y0 = (row + quietZone) * module
                for y in y0..<(y0 + module) {
                    let rowBase = y * bytesPerRow + x0 * 4
                    for x in 0..<module {
                        let p = rowBase + x * 4
                        pixels[p] = 0
                        pixels[p + 1] = 0
                        pixels[p + 2] = 0
                        pixels[p + 3] = 255
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: pixelSize, height: pixelSize, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}