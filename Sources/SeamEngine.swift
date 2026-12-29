import CoreGraphics
import Foundation

enum SeamInputError: LocalizedError {
    case notEnoughImages
    case mismatchedDimensions
    case unreadableImage
    case noReliableOverlap(Int)
    case outputTooLarge
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .notEnoughImages: return "至少选择两张截图。"
        case .mismatchedDimensions: return "截图尺寸不一致，请选择同一台设备的截图。"
        case .unreadableImage: return "有一张截图读取失败，请重新选择后再试。"
        case .noReliableOverlap(let index): return "第 \(index) 张与第 \(index + 1) 张没有找到可靠重叠。请检查顺序，并保留几行相同内容。"
        case .outputTooLarge: return "合成长图会占用过多内存，请减少截图张数后再试。"
        case .renderFailed: return "生成长图失败，请重试。"
        }
    }
}

struct SeamResult {
    let image: CGImage
    let shifts: [Int]
}

enum SeamEngine {
    static func combine(_ images: [CGImage], align: Bool) throws -> SeamResult {
        guard images.count >= 2 else { throw SeamInputError.notEnoughImages }
        let width = images[0].width
        let height = images[0].height
        guard images.allSatisfy({ $0.width == width && $0.height == height }) else {
            throw SeamInputError.mismatchedDimensions
        }

        var shifts: [Int] = []
        if align {
            let signatures = try images.map { image -> Signature in
                guard let signature = signature(image) else { throw SeamInputError.renderFailed }
                return signature
            }
            for index in 1..<images.count {
                guard let shift = estimateShift(signatures[index - 1], signatures[index]) else {
                    throw SeamInputError.noReliableOverlap(index)
                }
                shifts.append(shift)
            }
        } else {
            // With alignment off, stack whole screenshots instead of guessing
            // a half-screen overlap and silently cropping real content.
            shifts = Array(repeating: height, count: images.count - 1)
        }

        return try render(images, shifts: shifts)
    }

    static func render(_ images: [CGImage], shifts: [Int]) throws -> SeamResult {
        let width = images[0].width
        let height = images[0].height
        var offsets = [0]
        for shift in shifts { offsets.append(offsets.last! + shift) }
        let outputHeight = offsets.last! + height
        guard outputHeight > 0, Int64(width) * Int64(outputHeight) <= 80_000_000 else {
            throw SeamInputError.outputTooLarge
        }
        guard let context = CGContext(data: nil, width: width, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw SeamInputError.renderFailed
        }
        context.interpolationQuality = .none
        // Put each seam inside the actual overlap, away from its edges and
        // from the usual fixed bars when the overlap is large enough.
        let seams = shifts.map { shift -> Int in
            let overlap = height - shift
            if overlap <= 0 { return height }
            let margin = min(Int(Double(height) * 0.05), overlap / 4)
            return min(height, max(shift, (shift + margin + height - margin) / 2))
        }
        for index in images.indices {
            let start = index == 0 ? 0 : seams[index - 1] - shifts[index - 1]
            let end = index == images.count - 1 ? height : seams[index]
            if end == start { continue }
            guard start >= 0, end > start, end <= height,
                  let crop = images[index].cropping(to: CGRect(x: 0, y: start, width: width, height: end - start)) else {
                throw SeamInputError.renderFailed
            }
            let outputY = outputHeight - offsets[index] - end
            context.draw(crop, in: CGRect(x: 0, y: outputY, width: width, height: end - start))
        }
        guard let result = context.makeImage() else { throw SeamInputError.renderFailed }
        return SeamResult(image: result, shifts: shifts)
    }

    // MARK: - Alignment matching
    //
    // The matcher works on a narrow grayscale signature plus an edge map.
    // Fixed bars (status bar, title/search header, tab bar) are detected from
    // rows that stay identical between the two screenshots and are excluded
    // from both sides of the comparison. The score is a capped, edge-weighted
    // difference, so sparse animated particles and JPEG noise cannot dominate
    // it, while repeated list rows still have to win by a clear margin over
    // the next distinct peak before a shift is accepted.

    private struct MatchScore {
        let value: Double
        let detailRatio: Double
        let bandHeight: Int
    }

    private static func estimateShift(_ a: Signature, _ b: Signature) -> Int? {
        let height = a.height
        let bars = fixedBars(a, b)
        if let shift = attemptShift(a, b, bars: bars) { return shift }
        // Translucent chrome (liquid-glass nav/search/tab bars) defeats the
        // identical-row detection: content scrolling behind the blur makes
        // the header look like content, so blurred overlay rows pollute the
        // scoring band and a true match on a dark repeated-row list scores
        // above the reliability threshold. Retry once with a minimum
        // chrome exclusion (top ~16%, bottom ~12.5% of height); the same
        // reliability bar applies, so wrong order / no overlap still fail.
        let expanded = (top: max(bars.top, Int(Double(height) * 0.16)),
                        bottom: max(bars.bottom, Int(Double(height) * 0.125)))
        if expanded.top != bars.top || expanded.bottom != bars.bottom {
            return attemptShift(a, b, bars: expanded)
        }
        return nil
    }

    private static func attemptShift(_ a: Signature, _ b: Signature,
                                     bars: (top: Int, bottom: Int)) -> Int? {
        let height = a.height
        let minBand = max(64, height / 28)
        // The visible content overlap must leave a usable band between the
        // fixed header of the second shot and the fixed footer of the first.
        let maxShift = height - bars.top - bars.bottom - minBand
        let minShift = max(24, height / 80)
        guard maxShift > minShift else { return nil }

        if let same = score(a, b, shift: 0, bars: bars, rowStep: 2), same.value < 0.8 {
            return 0
        }

        var coarse: [(score: Double, shift: Int)] = []
        coarse.reserveCapacity((maxShift - minShift) / 2 + 1)
        for shift in stride(from: minShift, through: maxShift, by: 2) {
            if let result = score(a, b, shift: shift, bars: bars, rowStep: 4) {
                coarse.append((result.value, shift))
            }
        }
        coarse.sort { $0.score < $1.score }

        let peakSeparation = max(18, height / 110)
        var seeds: [Int] = []
        for candidate in coarse where !seeds.contains(where: { abs($0 - candidate.shift) < peakSeparation }) {
            seeds.append(candidate.shift)
            if seeds.count == 8 { break }
        }

        var refined: [(score: Double, shift: Int, detailRatio: Double)] = []
        for seed in seeds {
            for shift in max(minShift, seed - 3)...min(maxShift, seed + 3) {
                if let result = score(a, b, shift: shift, bars: bars, rowStep: 1) {
                    refined.append((result.value, shift, result.detailRatio))
                }
            }
        }
        refined.sort { $0.score < $1.score }
        guard let best = refined.first else { return nil }
        let second = refined.first(where: { abs($0.shift - best.shift) >= peakSeparation })?.score
            ?? .greatestFiniteMagnitude
        let margin = second - best.score
        let reliable = (best.score < 9.0 && best.detailRatio > 0.012
                        && (margin > 2.2 || second > best.score * 1.35 + 0.8))
            || (best.score < 4.5 && best.detailRatio > 0.008 && margin > 1.0)
        return reliable ? best.shift : nil
    }

    /// Detects fixed top/bottom bars: rows that are (nearly) identical at the
    /// same y in both screenshots. Brief differing runs (particles, clocks)
    /// inside a bar are tolerated; a sustained differing run ends the bar.
    private static func fixedBars(_ a: Signature, _ b: Signature) -> (top: Int, bottom: Int) {
        let height = a.height
        var rowDiff = [Double](repeating: 0, count: height)
        for y in 0..<height {
            let row = y * a.width
            var total = 0
            for x in 0..<a.width {
                total += abs(Int(a.gray[row + x]) - Int(b.gray[row + x]))
            }
            rowDiff[y] = Double(total) / Double(a.width)
        }
        // Smooth over ~21 rows so single particle rows do not break a bar.
        let window = max(5, (height / 140) | 1)
        let half = window / 2
        var smoothed = [Double](repeating: 0, count: height)
        var running = 0.0
        for y in 0..<height {
            running += rowDiff[y]
            if y - window >= 0 { running -= rowDiff[y - window] }
            let count = min(y + 1, window)
            smoothed[y] = running / Double(count)
        }
        // Centre the trailing average approximately by shifting the lookup.
        func diff(at y: Int) -> Double {
            smoothed[min(height - 1, y + half)]
        }

        let badLimit = max(24, height / 64)
        var top = 0
        var bad = 0
        for y in 0..<Int(Double(height) * 0.26) {
            if diff(at: y) < 5.0 {
                top = y
                bad = 0
            } else {
                bad += 1
                if bad > badLimit && top > height * 3 / 100 { break }
            }
        }
        var bottom = 0
        bad = 0
        for y in stride(from: height - 1, through: Int(Double(height) * 0.82), by: -1) {
            if diff(at: y) < 5.0 {
                bottom = height - 1 - y
                bad = 0
            } else {
                bad += 1
                if bad > badLimit && bottom > height * 2 / 100 { break }
            }
        }
        let margin = max(12, height / 120)
        return (min(Int(Double(height) * 0.26), top + margin),
                min(Int(Double(height) * 0.18), bottom + margin))
    }

    private struct Signature {
        let gray: [UInt8]
        let edges: [UInt8]
        let width: Int
        let height: Int
    }

    private static func signature(_ image: CGImage) -> Signature? {
        let sampleWidth = min(120, image.width)
        let sampleHeight = image.height
        var gray = [UInt8](repeating: 0, count: sampleWidth * sampleHeight)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: sampleWidth, height: sampleHeight,
                                          bitsPerComponent: 8, bytesPerRow: sampleWidth,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            // No flip transform: drawing the CGImage directly leaves the
            // bitmap rows in top-to-bottom image order. The previous
            // translate/scale flip stored every signature upside down, which
            // reversed the overlap relation and made real matches score as
            // unreliable.
            context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
            return true
        }
        guard drawn else { return nil }
        var edges = [UInt8](repeating: 0, count: sampleWidth * sampleHeight)
        for y in 1..<sampleHeight {
            let row = y * sampleWidth
            for x in 1..<sampleWidth {
                let p = row + x
                let dx = abs(Int(gray[p]) - Int(gray[p - 1]))
                let dy = abs(Int(gray[p]) - Int(gray[p - sampleWidth]))
                edges[p] = UInt8(min(255, dx + dy))
            }
        }
        return Signature(gray: gray, edges: edges, width: sampleWidth, height: sampleHeight)
    }

    private static func score(_ a: Signature, _ b: Signature, shift: Int,
                              bars: (top: Int, bottom: Int), rowStep: Int) -> MatchScore? {
        let height = a.height
        let overlap = height - shift
        // b rows [lo, hi) are compared with a rows [lo + shift, hi + shift).
        // Both must stay clear of the fixed header (b side) and fixed footer
        // (either side), otherwise fixed chrome is matched against content.
        let lo = bars.top
        let hi = min(overlap, height - bars.bottom, height - bars.bottom - shift)
        guard hi - lo >= max(48, height / 32) else { return nil }
        var total = 0.0
        var weightSum = 0.0
        var detail = 0
        var samples = 0
        for y in stride(from: lo, to: hi, by: rowStep) {
            let aRow = (y + shift) * a.width
            let bRow = y * b.width
            for x in 0..<a.width {
                let ai = aRow + x
                let bi = bRow + x
                let edge = max(Int(a.edges[ai]), Int(b.edges[bi]))
                if edge > 16 { detail += 1 }
                samples += 1
                let weight = 1.0 + Double(min(edge, 64)) / 16.0
                let tone = min(48, abs(Int(a.gray[ai]) - Int(b.gray[bi])))
                let gradient = min(48, abs(Int(a.edges[ai]) - Int(b.edges[bi])))
                total += (Double(tone) + 0.7 * Double(gradient)) * weight
                weightSum += weight
            }
        }
        guard weightSum > 0, samples > 0 else { return nil }
        return MatchScore(value: total / weightSum,
                          detailRatio: Double(detail) / Double(samples),
                          bandHeight: hi - lo)
    }
}
