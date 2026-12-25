import Foundation
import CoreGraphics
import UIKit

/// 100% pure-Swift ISO/IEC 18004 QR Code encoder (Byte mode, ECC Level L, Versions 1..10, up to 271 bytes).
/// ZERO CoreImage / EAGL / GPU dependency — immune to iOS 17 CoreImage EAGLContext crashes!
enum PureSwiftQRCode {
    private struct VersionSpec {
        let version: Int
        let size: Int
        let dataCodewords: Int
        let ecPerBlock: Int
        let blocks: Int
        let alignment: [Int]
    }

    // ECC Level L capacity table for Versions 1..10 (covers all Steam QR URLs easily, typically ~45-90 bytes)
    private static let specs: [VersionSpec] = [
        VersionSpec(version: 1,  size: 21, dataCodewords: 19,  ecPerBlock: 7,  blocks: 1, alignment: []),
        VersionSpec(version: 2,  size: 25, dataCodewords: 34,  ecPerBlock: 10, blocks: 1, alignment: [6, 18]),
        VersionSpec(version: 3,  size: 29, dataCodewords: 55,  ecPerBlock: 15, blocks: 1, alignment: [6, 22]),
        VersionSpec(version: 4,  size: 33, dataCodewords: 80,  ecPerBlock: 20, blocks: 1, alignment: [6, 26]),
        VersionSpec(version: 5,  size: 37, dataCodewords: 108, ecPerBlock: 26, blocks: 1, alignment: [6, 30]),
        VersionSpec(version: 6,  size: 41, dataCodewords: 136, ecPerBlock: 18, blocks: 2, alignment: [6, 34]),
        VersionSpec(version: 7,  size: 45, dataCodewords: 156, ecPerBlock: 20, blocks: 2, alignment: [6, 22, 38]),
        VersionSpec(version: 8,  size: 49, dataCodewords: 194, ecPerBlock: 24, blocks: 2, alignment: [6, 24, 42]),
        VersionSpec(version: 9,  size: 53, dataCodewords: 232, ecPerBlock: 30, blocks: 2, alignment: [6, 26, 46]),
        VersionSpec(version: 10, size: 57, dataCodewords: 274, ecPerBlock: 18, blocks: 4, alignment: [6, 28, 50]),
    ]

    static func renderImage(from text: String, moduleSize: CGFloat = 8, quietZone: Int = 4) -> UIImage? {
        guard let matrix = encode(text: text) else { return nil }
        let n = matrix.count
        let total = n + quietZone * 2
        let side = CGFloat(total) * moduleSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            UIColor.black.setFill()
            for r in 0..<n {
                for c in 0..<n where matrix[r][c] {
                    ctx.fill(CGRect(
                        x: CGFloat(c + quietZone) * moduleSize,
                        y: CGFloat(r + quietZone) * moduleSize,
                        width: moduleSize,
                        height: moduleSize
                    ))
                }
            }
        }
    }

    static func encode(text: String) -> [[Bool]]? {
        let bytes = Array(text.utf8)
        // Byte mode header: 4 bits mode (0100) + count bits (8 bits for v1..9, 16 bits for v10+)
        guard let spec = specs.first(where: { spec in
            let countBits = spec.version <= 9 ? 8 : 16
            let neededBits = 4 + countBits + bytes.count * 8
            return neededBits <= spec.dataCodewords * 8
        }) else { return nil }

        // 1. Build data bit stream
        var bits: [Bool] = []
        func appendBits(_ val: Int, count: Int) {
            for i in stride(from: count - 1, through: 0, by: -1) {
                bits.append(((val >> i) & 1) != 0)
            }
        }
        appendBits(0b0100, count: 4) // Byte mode
        appendBits(bytes.count, count: spec.version <= 9 ? 8 : 16)
        for b in bytes { appendBits(Int(b), count: 8) }

        let capBits = spec.dataCodewords * 8
        let term = min(4, capBits - bits.count)
        appendBits(0, count: term)
        while bits.count % 8 != 0 { bits.append(false) }

        var dataBytes: [UInt8] = []
        for i in stride(from: 0, to: bits.count, by: 8) {
            var v: UInt8 = 0
            for j in 0..<8 { v = (v << 1) | (bits[i + j] ? 1 : 0) }
            dataBytes.append(v)
        }
        let padBytes: [UInt8] = [0xEC, 0x11]
        var padIdx = 0
        while dataBytes.count < spec.dataCodewords {
            dataBytes.append(padBytes[padIdx % 2])
            padIdx += 1
        }

        // 2. Split into RS blocks and interleave data + EC codewords
        let numBlocks = spec.blocks
        let shortLen = spec.dataCodewords / numBlocks
        let numLong = spec.dataCodewords % numBlocks
        let numShort = numBlocks - numLong

        var dataBlocks: [[UInt8]] = []
        var ecBlocks: [[UInt8]] = []
        let gen = rsGenerator(degree: spec.ecPerBlock)
        var offset = 0
        for b in 0..<numBlocks {
            let len = shortLen + (b >= numShort ? 1 : 0)
            let block = Array(dataBytes[offset..<(offset + len)])
            offset += len
            dataBlocks.append(block)
            ecBlocks.append(rsRemainder(data: block, generator: gen))
        }

        var codewords: [UInt8] = []
        let maxDataLen = shortLen + (numLong > 0 ? 1 : 0)
        for i in 0..<maxDataLen {
            for b in 0..<numBlocks where i < dataBlocks[b].count {
                codewords.append(dataBlocks[b][i])
            }
        }
        for i in 0..<spec.ecPerBlock {
            for b in 0..<numBlocks {
                codewords.append(ecBlocks[b][i])
            }
        }

        // 3. Place function patterns
        let n = spec.size
        var modules = Array(repeating: Array(repeating: false, count: n), count: n)
        var isFunction = Array(repeating: Array(repeating: false, count: n), count: n)

        func setFunc(_ r: Int, _ c: Int, _ val: Bool) {
            guard r >= 0 && r < n && c >= 0 && c < n else { return }
            modules[r][c] = val
            isFunction[r][c] = true
        }

        // Timing patterns
        for i in 0..<n {
            setFunc(6, i, i % 2 == 0)
            setFunc(i, 6, i % 2 == 0)
        }

        // Finder patterns + separators
        func drawFinder(_ cr: Int, _ cc: Int) {
            for dr in -4...4 {
                for dc in -4...4 {
                    let dist = max(abs(dr), abs(dc))
                    let val = (dist != 2 && dist != 4)
                    setFunc(cr + dr, cc + dc, val)
                }
            }
        }
        drawFinder(3, 3)
        drawFinder(3, n - 4)
        drawFinder(n - 4, 3)

        // Alignment patterns
        for r in spec.alignment {
            for c in spec.alignment {
                if (r == 6 && c == 6) || (r == 6 && c == n - 7) || (r == n - 7 && c == 6) { continue }
                for dr in -2...2 {
                    for dc in -2...2 {
                        setFunc(r + dr, c + dc, max(abs(dr), abs(dc)) != 1)
                    }
                }
            }
        }

        // Reserve format info + dark module
        for i in 0...8 {
            if i != 6 { setFunc(8, i, false); setFunc(i, 8, false) }
        }
        for i in 0..<8 {
            setFunc(8, n - 1 - i, false)
            setFunc(n - 1 - i, 8, false)
        }
        setFunc(n - 8, 8, true)

        // Version information bits (for version >= 7)
        if spec.version >= 7 {
            let vBits = versionInfoBits(spec.version)
            for i in 0..<18 {
                let bit = ((vBits >> i) & 1) != 0
                let a = n - 11 + (i % 3)
                let b = i / 3
                setFunc(a, b, bit)
                setFunc(b, a, bit)
            }
        }

        // 4. Place data bits in zig-zag order
        var bitIdx = 0
        let totalBits = codewords.count * 8
        var right = n - 1
        while right >= 1 {
            if right == 6 { right -= 1 }
            let upward = ((right + 1) & 2) == 0
            for step in 0..<n {
                let r = upward ? (n - 1 - step) : step
                for dx in 0..<2 {
                    let c = right - dx
                    if !isFunction[r][c] {
                        var bit = false
                        if bitIdx < totalBits {
                            bit = ((codewords[bitIdx >> 3] >> (7 - (bitIdx & 7))) & 1) != 0
                            bitIdx += 1
                        }
                        modules[r][c] = bit
                    }
                }
            }
            right -= 2
        }

        // 5. Choose best mask (0..7) minimizing penalty
        var bestMask = 0
        var bestPenalty = Int.max
        var bestGrid = modules
        for mask in 0..<8 {
            var cand = modules
            for r in 0..<n {
                for c in 0..<n where !isFunction[r][c] {
                    if maskCondition(mask, r, c) { cand[r][c].toggle() }
                }
            }
            drawFormatBits(&cand, mask: mask)
            let p = penaltyScore(cand)
            if p < bestPenalty {
                bestPenalty = p
                bestMask = mask
                bestGrid = cand
            }
        }
        _ = bestMask
        return bestGrid
    }

    private static func maskCondition(_ mask: Int, _ r: Int, _ c: Int) -> Bool {
        switch mask {
        case 0: return (r + c) % 2 == 0
        case 1: return r % 2 == 0
        case 2: return c % 3 == 0
        case 3: return (r + c) % 3 == 0
        case 4: return ((r / 2) + (c / 3)) % 2 == 0
        case 5: return ((r * c) % 2 + (r * c) % 3) == 0
        case 6: return (((r * c) % 2 + (r * c) % 3) % 2) == 0
        case 7: return (((r + c) % 2 + (r * c) % 3) % 2) == 0
        default: return false
        }
    }

    private static func drawFormatBits(_ m: inout [[Bool]], mask: Int) {
        let n = m.count
        // ECC Level L = 01
        let data = (0b01 << 3) | mask
        var rem = data
        for _ in 0..<10 { rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537) }
        let bits = ((data << 10) | rem) ^ 0x5412

        // First copy (around top-left finder): bits 0..5 -> col 8 rows 0..5, bit 6 -> (7,8), bit 7 -> (8,8),
        // bit 8 -> (8,7), bits 9..14 -> row 8 cols 5..0
        for i in 0...5 { m[i][8] = ((bits >> i) & 1) != 0 }
        m[7][8] = ((bits >> 6) & 1) != 0
        m[8][8] = ((bits >> 7) & 1) != 0
        m[8][7] = ((bits >> 8) & 1) != 0
        for i in 9..<15 { m[8][14 - i] = ((bits >> i) & 1) != 0 }

        // Second copy (around top-right & bottom-left finders):
        // bits 0..7 -> row 8 cols (n-1)..(n-8), bits 8..14 -> col 8 rows (n-7)..(n-1)
        for i in 0..<8 { m[8][n - 1 - i] = ((bits >> i) & 1) != 0 }
        for i in 8..<15 { m[n - 15 + i][8] = ((bits >> i) & 1) != 0 }
        m[n - 8][8] = true
    }

    private static func versionInfoBits(_ version: Int) -> Int {
        var rem = version
        for _ in 0..<12 { rem = (rem << 1) ^ (((rem >> 11) & 1) * 0x1F25) }
        return (version << 12) | rem
    }

    private static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var x = a, y = b, z: UInt8 = 0
        for _ in 0..<8 {
            if (y & 1) != 0 { z ^= x }
            let hi = (x & 0x80) != 0
            x <<= 1
            if hi { x ^= 0x1D }
            y >>= 1
        }
        return z
    }

    private static func rsGenerator(degree: Int) -> [UInt8] {
        var poly: [UInt8] = [1]
        var root: UInt8 = 1
        for _ in 0..<degree {
            var next = Array(repeating: UInt8(0), count: poly.count + 1)
            for i in 0..<poly.count {
                next[i] ^= poly[i]
                next[i + 1] ^= gfMul(poly[i], root)
            }
            poly = next
            root = gfMul(root, 2)
        }
        return Array(poly.dropFirst())
    }

    private static func rsRemainder(data: [UInt8], generator: [UInt8]) -> [UInt8] {
        var rem = Array(repeating: UInt8(0), count: generator.count)
        for b in data {
            let factor = b ^ rem[0]
            rem.removeFirst()
            rem.append(0)
            for i in 0..<generator.count {
                rem[i] ^= gfMul(generator[i], factor)
            }
        }
        return rem
    }

    private static func penaltyScore(_ m: [[Bool]]) -> Int {
        let n = m.count
        var score = 0
        for r in 0..<n {
            var run = 1
            for c in 1..<n {
                if m[r][c] == m[r][c - 1] { run += 1 }
                else { if run >= 5 { score += 3 + (run - 5) }; run = 1 }
            }
            if run >= 5 { score += 3 + (run - 5) }
        }
        for c in 0..<n {
            var run = 1
            for r in 1..<n {
                if m[r][c] == m[r - 1][c] { run += 1 }
                else { if run >= 5 { score += 3 + (run - 5) }; run = 1 }
            }
            if run >= 5 { score += 3 + (run - 5) }
        }
        for r in 0..<(n - 1) {
            for c in 0..<(n - 1) {
                let v = m[r][c]
                if v == m[r][c + 1] && v == m[r + 1][c] && v == m[r + 1][c + 1] { score += 3 }
            }
        }
        return score
    }
}
