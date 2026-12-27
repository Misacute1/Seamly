import CoreGraphics
import Foundation

enum StitchInputError: LocalizedError {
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

struct StitchResult {
    let image: CGImage
    let shifts: [Int]
}

enum StitchEngine {
    static func combine(_ images: [CGImage], align: Bool) throws -> StitchResult {
        guard images.count >= 2 else { throw StitchInputError.notEnoughImages }
        let width = images[0].width
        let height = images[0].height
        guard images.allSatisfy({ $0.width == width && $0.height == height }) else {
            throw StitchInputError.mismatchedDimensions
        }

        var shifts: [Int] = []
        if align {
            let signatures = try images.map { image -> Signature in
                guard let signature = signature(image) else { throw StitchInputError.renderFailed }
                return signature
            }
            for index in 1..<images.count {
                guard let shift = estimateShift(signatures[index - 1], signatures[index]) else {
                    throw StitchInputError.noReliableOverlap(index)
                }
                shifts.append(shift)
            }
        } else {
            // With alignment off, stack whole screenshots instead of guessing
            // a half-screen overlap and silently cropping real content.
            shifts = Array(repeating: height, count: images.count - 1)
        }

        var offsets = [0]
        for shift in shifts { offsets.append(offsets.last! + shift) }
        let outputHeight = offsets.last! + height
        guard outputHeight > 0, Int64(width) * Int64(outputHeight) <= 80_000_000 else {
            throw StitchInputError.outputTooLarge
        }
        guard let context = CGContext(data: nil, width: width, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw StitchInputError.renderFailed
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
                throw StitchInputError.renderFailed
            }
            let outputY = outputHeight - offsets[index] - end
            context.draw(crop, in: CGRect(x: 0, y: outputY, width: width, height: end - start))
        }
        guard let result = context.makeImage() else { throw StitchInputError.renderFailed }
        return StitchResult(image: result, shifts: shifts)
    }

    private static func estimateShift(_ a: Signature, _ b: Signature) -> Int? {
        let height = a.height
        let minShift = max(20, Int(Double(height) * 0.03))
        let maxShift = min(Int(Double(height) * 0.88), height - 80)
        guard maxShift > minShift else { return nil }
        var coarse: [(score: Double, shift: Int)] = []
        for shift in stride(from: minShift, through: maxShift, by: 2) {
            coarse.append((score(a, b, shift: shift, rowStep: 4), shift))
        }
        coarse.sort { $0.score < $1.score }
        var candidates: [Int] = []
        for candidate in coarse where !candidates.contains(where: { abs($0 - candidate.shift) < 22 }) {
            candidates.append(candidate.shift)
            if candidates.count == 6 { break }
        }
        var refined: [(score: Double, shift: Int)] = []
        for candidate in candidates {
            for shift in max(minShift, candidate - 4)...min(maxShift, candidate + 4) {
                refined.append((score(a, b, shift: shift, rowStep: 1), shift))
            }
        }
        refined.sort { $0.score < $1.score }
        guard let best = refined.first else { return nil }
        let second = refined.first(where: { abs($0.shift - best.shift) >= 18 })?.score ?? .greatestFiniteMagnitude
        guard best.score < 1250, second > best.score * 1.08 || second - best.score > 30 else { return nil }
        return best.shift
    }

    private struct Signature {
        let bytes: [UInt8]
        let width: Int
        let height: Int
    }

    private static func signature(_ image: CGImage) -> Signature? {
        let sampleWidth = min(84, image.width)
        let sampleHeight = image.height
        var pixels = [UInt8](repeating: 0, count: sampleWidth * sampleHeight * 4)
        guard let context = CGContext(data: &pixels, width: sampleWidth, height: sampleHeight,
                                      bitsPerComponent: 8, bytesPerRow: sampleWidth * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.translateBy(x: 0, y: CGFloat(sampleHeight))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
        return Signature(bytes: pixels, width: sampleWidth, height: sampleHeight)
    }

    private static func score(_ a: Signature, _ b: Signature, shift: Int, rowStep: Int) -> Double {
        let overlap = a.height - shift
        let top = min(Int(Double(a.height) * 0.12), overlap / 4)
        let bottom = a.height - shift - min(Int(Double(a.height) * 0.09), overlap / 4)
        guard bottom > top else { return .greatestFiniteMagnitude }
        var total = 0.0
        var count = 0
        for y in stride(from: top, to: bottom, by: rowStep) {
            let firstRow = (y + shift) * a.width * 4
            let secondRow = y * b.width * 4
            for x in 0..<a.width {
                let ai = firstRow + x * 4
                let bi = secondRow + x * 4
                for channel in 0..<3 {
                    let delta = Int(a.bytes[ai + channel]) - Int(b.bytes[bi + channel])
                    total += Double(delta * delta)
                    count += 1
                }
            }
        }
        return total / Double(max(count, 1))
    }
}
