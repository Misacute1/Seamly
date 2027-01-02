import CoreGraphics
import Foundation

enum SeamInputError: LocalizedError {
    case notEnoughImages
    case mismatchedDimensions
    case unreadableImage
    case noReliableOverlap(Int)
    case outputTooLarge(Int, Int, Int)
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .notEnoughImages: return "至少选择两张截图。"
        case .mismatchedDimensions: return "截图尺寸不一致，请选择同一台设备的截图。"
        case .unreadableImage: return "有一张截图读取失败，请重新选择后再试。"
        case .noReliableOverlap(let index): return "第 \(index) 张与第 \(index + 1) 张没有找到可靠重叠。请检查顺序，并保留几行相同内容。"
        case .outputTooLarge(let width, let height, let count):
            return "\(count) 张截图合成后长图为 \(width)×\(height)，超过单张长图上限。请分两批拼接，或减少张数后再试。"
        case .renderFailed: return "生成长图失败，请重试。"
        }
    }
}

struct SeamResult {
    let image: CGImage
    let shifts: [Int]
    /// Signatures render computed for the source images (capped
    /// count, see render), handed back so seam adjustment can
    /// reuse them instead of re-rendering a signature for every
    /// source image on every slider tick.
    var signatures: [SeamEngine.Signature?] = []
    /// Fixed bars detected per seam pair during render, handed
    /// back like signatures: bars depend only on the signature
    /// pair, yet every seam-adjust slider tick re-ran the
    /// full-height bar detection for every seam (79 passes on an
    /// 80-frame recording) to rediscover the same values. Nil
    /// where the overlap was too small to scan; a later tick
    /// that widens that overlap computes it then.
    var bars: [(top: Int, bottom: Int)?] = []
    /// Range of input images actually stitched. When the batch contains a
    /// discontinuity, combine auto-breaks at the unreliable seam and only
    /// stitches one continuous segment; this range says which one.
    var usedRange: Range<Int> = 0..<0
    var usedCount: Int { usedRange.count }
}

enum SeamEngine {
    static func combine(_ images: [CGImage], align: Bool,
                        keepFirstIfBroken: Bool = true,
                        recording: Bool = false) throws -> SeamResult {
        guard images.count >= 2 else { throw SeamInputError.notEnoughImages }
        let width = images[0].width
        let height = images[0].height
        guard images.allSatisfy({ $0.width == width && $0.height == height }) else {
            throw SeamInputError.mismatchedDimensions
        }

        var shifts: [Int] = []
        // Pair shifts from the recording DP pass, reused by the
        // segment fallback below instead of re-running every pair's
        // full candidate search (variants included) a second time.
        var precomputedRecordingShifts: [Int?]? = nil
        var recordingDropFirst = false
        if align, recording {
            // Recording frames are one continuous scroll: collect every
            // pair's candidate peaks first, then choose the whole shift
            // sequence by dynamic programming with velocity continuity.
            // Falls through to the segment logic below if any pair has
            // no candidates at all.
            guard var previous = signature(images[0]) else { throw SeamInputError.renderFailed }
            var allCandidates: [[(shift: Int, score: Double)]] = []
            var pairShifts: [Int?] = []
            for index in 1..<images.count {
                guard let current = signature(images[index]) else { throw SeamInputError.renderFailed }
                let candidates = estimateCandidates(previous, current, relaxed: true, bestEffort: true)
                allCandidates.append(candidates.peaks)
                pairShifts.append(candidates.shift)
                previous = current
            }
            precomputedRecordingShifts = pairShifts
            // A lone first frame whose best peak still scores badly is
            // the picker transition, not page content: drop it.
            var start = 0
            // Only drop when the next pair is clean by comparison: a
            // picker transition is followed by a good match, while a
            // fast first scroll scores badly on every pair and
            // dropping it loses the top of the page for nothing.
            if images.count > 2, let firstBest = allCandidates.first?.map(\.score).min(),
               let secondBest = allCandidates.dropFirst().first?.map(\.score).min(),
               firstBest > 14, secondBest < firstBest * 0.6 {
                start = 1
                recordingDropFirst = true
            }
            if let sequence = sequenceShifts(Array(allCandidates[start...])) {
                let range = start..<images.count
                var result = try render(Array(images[range]), shifts: sequence)
                result.usedRange = range
                return result
            }
        }
        if align {
            // Stream signatures pairwise: only the previous signature stays
            // in memory, so a 15-20 shot batch does not retain every
            // signature (and its edge map) for the whole combine.
            guard var previous = signature(images[0]) else { throw SeamInputError.renderFailed }
            // Auto-break: a pair with no reliable overlap is a discontinuity
            // (unrelated screenshot mixed into the batch), not a failure.
            // Split into continuous segments and stitch the longest one
            // (earliest on a tie) instead of hard-failing. Picking the
            // most recent segment silently dropped the first screenshot
            // whenever any later pair broke.
            var segments: [(range: Range<Int>, shifts: [Int])] = []
            var segmentStart = 0
            var segmentShifts: [Int] = []
            var firstBreak: Int? = nil
            for index in 1..<images.count {
                guard let current = signature(images[index]) else { throw SeamInputError.renderFailed }
                // The first pair gets one relaxed retry: losing it drops
                // the top screenshot of the whole batch (reported 3/4).
                // Recording pairs were already searched (relaxed +
                // bestEffort, variants merged) for the DP pass; the
                // identical search here only burned time on the
                // fallback path. A nil there is nil here too.
                let shift: Int?
                if recording, let precomputed = precomputedRecordingShifts {
                    shift = precomputed[index - 1]
                } else {
                    shift = estimateShift(previous, current)
                        ?? ((index == 1 && keepFirstIfBroken)
                            ? estimateShift(previous, current, relaxed: true) : nil)
                }
                if let shift {
                    segmentShifts.append(shift)
                } else {
                    if firstBreak == nil { firstBreak = index }
                    segments.append((segmentStart..<index, segmentShifts))
                    segmentStart = index
                    segmentShifts = []
                }
                previous = current
            }
            segments.append((segmentStart..<images.count, segmentShifts))
            // Trim a judged picker first frame from the first
            // segment (and its shift) before any path below uses
            // the segments; see the recording join comment.
            var imageStart = 0
            if recording, recordingDropFirst, let first = segments.first,
               first.range.lowerBound == 0, first.range.count >= 2 {
                segments[0] = ((first.range.lowerBound + 1)..<first.range.upperBound,
                               Array(first.shifts.dropFirst()))
                imageStart = 1
            }
            if segments.count == 1 {
                if imageStart == 1 {
                    let range = 1..<images.count
                    var result = try render(Array(images[range]),
                                            shifts: segments[0].shifts)
                    result.usedRange = range
                    return result
                }
                shifts = segments[0].shifts
            } else if recording {
                // Recording frames are one continuous scroll: dropping to
                // the longest segment loses the top of the page (reported
                // twice: 5/9 kept, search box and first rows missing).
                // Join every segment in order; a broken seam stacks the
                // next frame whole, repeating at most that seam's overlap
                // instead of losing content. A lone first frame is the
                // picker transition, drop it.
                // Segment index and image index are different
                // things once the picker frame is trimmed from
                // inside the first segment: conflating them
                // skipped the whole first segment (real frames
                // included) or rendered from the wrong image.
                var segmentIndex = 0
                if segments.first?.range == 0..<1, segments.count > 1 {
                    segmentIndex = 1
                    imageStart = 1
                }
                var joined: [Int] = []
                var firstIncluded = true
                for segment in segments[segmentIndex...] {
                    // A seam shift belongs before every included
                    // segment except the first. Keying that on
                    // joined.isEmpty dropped the seam whenever the
                    // first included segment was a single frame
                    // (picker-trimmed head, or two breaks in a
                    // row): shifts came up one short and render
                    // threw renderFailed on a stitchable recording
                    // (partition simulation: 127 bad cases of
                    // n=2...9, zero after this fix).
                    if !firstIncluded {
                        // Never stack a whole frame (repeats a full
                        // screen at the tail); reuse the last known
                        // scroll step as the seam estimate.
                        // Last *nonzero* step: a static pair at the
                        // end of the previous segment made joined.last
                        // 0, so the next segment stacked at the same
                        // offset and its first frame duplicated the
                        // previous one instead of advancing the page
                        // (simulated: joined [700, 0] + segment [650]
                        // estimated seam 0, now 700).
                        joined.append(joined.last(where: { $0 > 0 })
                            ?? segment.shifts.first(where: { $0 > 0 })
                            ?? height * 2 / 3)
                    }
                    firstIncluded = false
                    joined.append(contentsOf: segment.shifts)
                }
                let range = imageStart..<images.count
                var result = try render(Array(images[range]), shifts: joined)
                result.usedRange = range
                return result
            } else {
                let usable = segments.filter { $0.range.count >= 2 }
                var chosen: (range: Range<Int>, shifts: [Int])? = nil
                for segment in usable
                where chosen == nil || segment.range.count > chosen!.range.count {
                    chosen = segment
                }
                guard let chosen else {
                    throw SeamInputError.noReliableOverlap(firstBreak ?? 1)
                }
                // Break right after the first shot: keep it stacked whole
                // on top instead of dropping the top of the page. The
                // overlap repeats once, but no content is lost. Recording
                // passes keepFirstIfBroken=false so a picker/transition
                // first frame is still dropped there.
                if keepFirstIfBroken, chosen.range.lowerBound == 1,
                   segments.first?.range == 0..<1 {
                    var result = try render(
                        Array(images[0..<chosen.range.upperBound]),
                        shifts: [height] + chosen.shifts)
                    result.usedRange = 0..<chosen.range.upperBound
                    return result
                }
                var result = try render(Array(images[chosen.range]), shifts: chosen.shifts)
                result.usedRange = chosen.range
                return result
            }
        } else {
            // With alignment off, stack whole screenshots instead of guessing
            // a half-screen overlap and silently cropping real content.
            shifts = Array(repeating: height, count: images.count - 1)
        }

        var result = try render(images, shifts: shifts)
        result.usedRange = 0..<images.count
        return result
    }

    static func render(_ images: [CGImage], shifts: [Int],
                       signatures providedSignatures: [Signature?]? = nil,
                       bars providedBars: [(top: Int, bottom: Int)?]? = nil) throws -> SeamResult {
        guard let first = images.first, shifts.count == images.count - 1,
              shifts.allSatisfy({ $0 >= 0 }),
              images.allSatisfy({ $0.width == first.width && $0.height == first.height }) else {
            throw SeamInputError.renderFailed
        }
        let width = first.width
        let height = images[0].height
        var offsets = [0]
        for shift in shifts { offsets.append(offsets.last! + shift) }
        let outputHeight = offsets.last! + height
        guard outputHeight > 0, Int64(width) * Int64(outputHeight) <= 80_000_000 else {
            throw SeamInputError.outputTooLarge(width, outputHeight, images.count)
        }
        guard let context = CGContext(data: nil, width: width, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw SeamInputError.renderFailed
        }
        context.interpolationQuality = .none
        // A seam shift beyond one screen (manual seam adjust, or a
        // stacked whole frame) leaves a gap band between slices.
        // Fill white first: untouched premultiplied pixels are
        // transparent, which JPEG export renders black.
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: outputHeight))
        // Put each seam inside the actual overlap where the two frames
        // already agree best (blank row / identical content), instead
        // of the geometric midpoint, which could cut through a text
        // line or a translucent fixed bar and leave a ghost slice.
        var seams: [Int] = []
        // Signatures are only needed when optimalSeam will actually
        // scan the overlap (overlap > 32); whole-frame stacks
        // and tiny overlaps take the
        // midpoint path. Computing a full-height signature for
        // every frame regardless wasted a downscale render per
        // image on every manual seam-adjust tick.
        var previousSignature: Signature? = nil
        var previousIndex = -1
        // Signature cache hand-back, capped by count AND bytes:
        // each signature is ~1.3 MB at phone height, so caching
        // a long recording's 80 frames would retain ~70 MB for
        // the seam panel. Sixteen covers screenshot/manual
        // batches; longer recordings recompute per render as
        // before. Count alone was not enough for manually
        // picked tall images: a 1320x20000 signature is ~9 MB
        // (112 samples x full height x RGB+edge), so sixteen
        // of them retained ~143 MB next to the source images
        // and risked a jetsam while dragging a seam slider.
        // Phone batches (16 x ~1.3 MB) stay under the byte cap
        // and keep the cache; tall batches recompute instead.
        let signatureBytes = min(112, width) * height * 4
        let cacheSignatures = images.count <= 16
            && signatureBytes * images.count <= 32_000_000
        var collectedSignatures: [Signature?] =
            (providedSignatures?.count == images.count
                ? providedSignatures!
                : Array(repeating: nil, count: images.count))
        var collectedBars: [(top: Int, bottom: Int)?] =
            (providedBars?.count == shifts.count
                ? providedBars!
                : Array(repeating: nil, count: shifts.count))
        func cachedSignature(_ index: Int) -> Signature? {
            if let providedSignatures,
               providedSignatures.count == images.count,
               let provided = providedSignatures[index] {
                return provided
            }
            return signature(images[index])
        }
        for index in shifts.indices {
            let shift = shifts[index]
            // Shift 0 scans too: a static-judged pair (recording
            // tail, duplicate shots) can still differ in a block
            // (video area, clock, badge), and the midpoint seam
            // cut straight through it (simulated 2868 frame,
            // changed rows 1400-1600: midpoint 1434 inside the
            // block, optimal seam in a zero-diff band). The scan
            // math is identical at shift 0 (b rows = a rows).
            let needsScan = height - shift > 32
            if needsScan, previousIndex != index {
                previousSignature = cachedSignature(index)
                previousIndex = index
            }
            let currentSignature = needsScan ? cachedSignature(index + 1) : nil
            if cacheSignatures {
                if let previousSignature {
                    collectedSignatures[index] = previousSignature
                }
                if let currentSignature {
                    collectedSignatures[index + 1] = currentSignature
                }
            }
            // Seams must advance monotonically in output coordinates.
            // Each optimal seam is picked inside its own overlap
            // [shift, height], but with small scroll steps the first
            // seam can sit near the bottom of its frame while the
            // next sits near the top of its frame; the middle image's
            // slice then inverts (start > end) and render threw
            // renderFailed on an otherwise good stitch (reproduced:
            // height 1920, shifts 100/100, seams 1824/196). Bound
            // each seam below by the previous seam's output position.
            // Clamp to the frame: a shift past one screen height
            // (seam slider +800) pushed the seam past the frame end
            // and render threw renderFailed on a valid adjustment.
            let lowerBound = min(height, index == 0 ? shift
                : max(shift, min(height, seams[index - 1] - shifts[index - 1] + 1)))
            if needsScan, let previousSignature, let currentSignature {
                // Rail columns excluded from the seam scan too:
                // compared at shifted y they mismatch everywhere
                // except the rail's own blank bands, so the seam
                // chased a rail gap and cut through content text
                // (synthetic: content blank band 1000-1100, rail
                // gap 850-950, seam landed 940 with rail columns
                // included, 1010 in the content blank excluded).
                let columns = fixedColumns(previousSignature,
                                           currentSignature)
                if collectedBars[index] == nil {
                    collectedBars[index] = fixedBars(previousSignature,
                                                     currentSignature,
                                                     columns: columns)
                }
                seams.append(optimalSeam(previousSignature, currentSignature,
                                         shift: shift, height: height,
                                         lowerBound: lowerBound,
                                         bars: collectedBars[index] ?? (0, 0),
                                         columns: columns))
            } else {
                seams.append(max(lowerBound,
                                 midpointSeam(shift: shift, height: height)))
            }
            // The next seam's "previous" is this seam's current
            // frame; keep it only when it was actually computed.
            previousSignature = currentSignature
            previousIndex = currentSignature == nil ? -1 : index + 1
        }
        for index in images.indices {
            let start = index == 0 ? 0 : max(0, seams[index - 1] - shifts[index - 1])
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
        var seamResult = SeamResult(image: result, shifts: shifts)
        if cacheSignatures { seamResult.signatures = collectedSignatures }
        seamResult.bars = collectedBars
        return seamResult
    }

    private static func midpointSeam(shift: Int, height: Int) -> Int {
        let overlap = height - shift
        if overlap <= 0 { return height }
        let margin = min(Int(Double(height) * 0.05), overlap / 4)
        return min(height, max(shift, (shift + margin + height - margin) / 2))
    }

    /// Seam row (in the first frame's coordinates) minimising the
    /// smoothed row difference inside the overlap. Rows where fixed
    /// chrome overlays one frame but not the other differ strongly,
    /// so the seam naturally avoids them when the overlap allows.
    private static func optimalSeam(_ a: Signature, _ b: Signature,
                                    shift: Int, height: Int,
                                    lowerBound: Int,
                                    bars: (top: Int, bottom: Int) = (0, 0),
                                    columns: (left: Int, right: Int) = (0, 0)) -> Int {
        let overlap = height - shift
        guard shift >= 0, overlap > 32 else {
            return max(lowerBound, midpointSeam(shift: shift, height: height))
        }
        let margin = min(Int(Double(height) * 0.05), overlap / 4)
        var lo = max(shift + margin, lowerBound)
        var hi = height - margin
        // Keep the seam out of the fixed chrome when the overlap
        // allows it. The 5% margin is thinner than a real header
        // (~300px) or tab bar (~240px) on a 2868-tall shot, so a
        // seam in a blank band could sit at shift+193: the first
        // slice already contains the whole header, then the
        // second slice starts inside it and repeats its lower
        // half (segmented control and all) mid-image; mirrored
        // at the tab bar. The row diff cannot see this — it only
        // compares rows at the seam, and the repeated chrome sits
        // below it. Synthetic periodic list (2868 tall, header
        // 300, tab 240, shift 700): old seam 893 (second slice
        // starts at header row 193), chrome-bounded seam starts
        // the second slice at row 300 exactly. Only for shift > 0:
        // a static pair's seam inside the header reconstructs it
        // once across the two slices, nothing repeats. When the
        // bounded range is too narrow to hold a blank band
        // (huge scroll step, or bars over-detected into blank
        // content), fall back to the margin range unchanged.
        if shift > 0 {
            let boundedLo = max(lo, shift + bars.top)
            let boundedHi = min(hi, height - bars.bottom)
            if boundedHi - boundedLo >= max(96, height / 24) {
                lo = boundedLo
                hi = boundedHi
            }
        }
        guard hi > lo else {
            return min(height, max(lowerBound,
                                   midpointSeam(shift: shift, height: height)))
        }
        // Band-sized diff array and every-other-column sampling:
        // the seam only needs the blank band's location, and the
        // full-width/full-height pass ran per seam per slider tick
        // during manual seam adjustment. Stride-2 sampling picks
        // the same band (synthetic check: seam within 2 rows).
        var rowDiff = [Double](repeating: 0, count: hi - lo)
        // Sample only the content columns (see render): rail
        // columns compared at shifted y add a mismatch floor
        // everywhere except the rail's own blank bands.
        var xLo = min(max(0, columns.left), a.width)
        var xHi = max(xLo, a.width - max(0, columns.right))
        if xHi - xLo < 16 { xLo = 0; xHi = a.width }
        let sampledColumns = stride(from: xLo, to: xHi, by: 2)
        let columnCount = max(1, (xHi - xLo + 1) / 2)
        for y in lo..<hi {
            let aRow = y * a.width
            let bRow = (y - shift) * b.width
            var total = 0
            for x in sampledColumns {
                let ai = (aRow + x) * 3
                let bi = (bRow + x) * 3
                total += abs(Int(a.rgb[ai]) - Int(b.rgb[bi]))
                    + abs(Int(a.rgb[ai + 1]) - Int(b.rgb[bi + 1]))
                    + abs(Int(a.rgb[ai + 2]) - Int(b.rgb[bi + 2]))
            }
            rowDiff[y - lo] = Double(total) / Double(columnCount * 3)
        }
        // Smooth over ~21 rows so the seam sits in a blank band,
        // not on a single accidentally-matching row inside text.
        let half = 10
        var prefix = [Double](repeating: 0, count: hi - lo + 1)
        for i in 0..<(hi - lo) { prefix[i + 1] = prefix[i] + rowDiff[i] }
        var bestY = (lo + hi) / 2
        var bestValue = Double.greatestFiniteMagnitude
        // Near-tie break toward the middle of the search range:
        // strict first-minimum put the seam on the first row of
        // a wide blank band, hard against the text above it, so
        // a shift estimate off by a few pixels ghosted that
        // text line. A tiny centre penalty (max 0.02, far below
        // any real row-diff gap) centres the seam in the band
        // without ever overriding a genuinely cleaner band
        // off-centre (simulated blank band 1450-1550 in
        // 1000..<2000: seam 1460 -> 1500).
        let mid = Double(lo + hi) / 2
        let halfRange = max(1.0, Double(hi - lo) / 2)
        for y in stride(from: lo, to: hi, by: 2) {
            let from = max(lo, y - half) - lo
            let to = min(hi, y + half) - lo
            let value = (prefix[to] - prefix[from]) / Double(to - from)
                + 0.02 * abs(Double(y) - mid) / halfRange
            if value < bestValue {
                bestValue = value
                bestY = y
            }
        }
        return bestY
    }

    // MARK: - Alignment matching
    //
    // The matcher works on a narrow RGB signature plus an edge map.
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
        /// Fraction of detail samples (edge in either frame) whose
        /// per-pixel difference is small. A true peak aligns nearly
        /// every text/icon edge; an alias peak on a white-dominant
        /// periodic list scores low overall (white matches white)
        /// while a fifth of its detail samples disagree outright.
        let matchedDetailRatio: Double
    }

    /// One pair's distinct candidate peaks, best score first. Recording
    /// sequences pick a path through these with velocity continuity
    /// instead of committing to each pair's greedy best peak.
    private struct ShiftCandidates {
        let shift: Int?
        let peaks: [(shift: Int, score: Double)]
    }

    private static func estimateShift(_ a: Signature, _ b: Signature, relaxed: Bool = false, bestEffort: Bool = false) -> Int? {
        estimateCandidates(a, b, relaxed: relaxed, bestEffort: bestEffort).shift
    }

    private static func estimateCandidates(_ a: Signature, _ b: Signature, relaxed: Bool = false, bestEffort: Bool = false) -> ShiftCandidates {
        let height = a.height
        // Columns first: fixedBars must exclude the rail too
        // (see below), so it needs the detection result.
        let columns = fixedColumns(a, b)
        let bars = fixedBars(a, b, columns: columns)
        // Recording DP is only as good as its candidate peaks. A weak
        // pass (best score > 6) may be missing the true peak that a
        // different chrome exclusion would find, so merge peaks from
        // the variants instead of committing to one pass alone —
        // including when a retry below is the pass that succeeded
        // (previously that path returned its peaks unmerged).
        // Scores from a variant that excludes more chrome are not
        // directly comparable: excluding rows can only lower the
        // score, so charge a penalty for the extra excluded
        // fraction before merging, or expanded-bars alias peaks
        // systematically beat true peaks in the DP.
        // Bar-variant passes overlap heavily (the weak-merge
        // variants re-ran the expanded/shrunk passes the retry
        // chain had just computed). Each pass is a full coarse
        // scan, so memoise per (bars, relaxed, bestEffort) for
        // this pair; results are identical, just not recomputed.
        // Fixed side columns (iPad sidebar, landscape nav rail,
        // split-view panel): identical at the same x in both
        // shots while content scrolls beside them. Top/bottom
        // bar exclusion cannot help — the rail rows sit inside
        // every scoring band and are compared at shifted y, so
        // they mismatch at the true shift exactly like polluting
        // chrome (synthetic 112-wide signature, 34-column rail,
        // shift 600: true peak scored 6.94 with matched detail
        // 0.76, failing the detail-aligned gate on every bar
        // variant; excluding the detected rail columns scored
        // 0.08 / 0.99). Detected once per pair, shared by every
        // variant pass below.
        var attemptCache: [String: ShiftCandidates] = [:]
        func attempt(_ bars: (top: Int, bottom: Int),
                     relaxed: Bool, bestEffort: Bool) -> ShiftCandidates {
            let key = "\(bars.top),\(bars.bottom),\(relaxed),\(bestEffort)"
            if let cached = attemptCache[key] { return cached }
            let result = attemptShift(a, b, bars: bars, columns: columns,
                                      relaxed: relaxed, bestEffort: bestEffort)
            attemptCache[key] = result
            return result
        }
        func mergedWeak(_ base: ShiftCandidates,
                        baseBars: (top: Int, bottom: Int)) -> ShiftCandidates {
            let weak = (base.peaks.map(\.score).min() ?? .infinity) > 6
            guard bestEffort, weak else { return base }
            var merged = base.peaks
            // Include the originally detected bars and the
            // single-side expansions: when a retry variant is the
            // weak pass that succeeded, the original pass's peaks
            // (which only failed the reliability bar, not the
            // search) were never merged, and when the first pass
            // succeeds weakly the single-side expansions never ran
            // at all. Either way the DP candidate pool missed peaks
            // a different chrome exclusion had already found.
            let variants: [(top: Int, bottom: Int)] = [
                bars,
                (max(bars.top, Int(Double(height) * 0.16)),
                 max(bars.bottom, Int(Double(height) * 0.125))),
                (max(bars.top, Int(Double(height) * 0.16)), bars.bottom),
                (bars.top, max(bars.bottom, Int(Double(height) * 0.125))),
                (bars.top, min(bars.bottom, Int(Double(height) * 0.09))),
                (min(bars.top, Int(Double(height) * 0.16)), bars.bottom),
                (min(bars.top, Int(Double(height) * 0.16)),
                 min(bars.bottom, Int(Double(height) * 0.09))),
                (bars.top, max(bars.bottom, Int(Double(height) * 0.09))),
                (max(bars.top, Int(Double(height) * 0.10)), bars.bottom),
                (max(bars.top, Int(Double(height) * 0.10)),
                 max(bars.bottom, Int(Double(height) * 0.09))),
                (bars.top, max(bars.bottom, Int(Double(height) * 0.36))),
                // Keyboard + chrome combos (see retry chain):
                // keyboard-only exclusion leaves a translucent
                // header polluting the band, header-only leaves
                // keyboard rows in it.
                (max(bars.top, Int(Double(height) * 0.16)),
                 max(bars.bottom, Int(Double(height) * 0.36))),
                (max(bars.top, Int(Double(height) * 0.10)),
                 max(bars.bottom, Int(Double(height) * 0.36))),
                (min(bars.top, Int(Double(height) * 0.16)),
                 max(bars.bottom, Int(Double(height) * 0.36))),
                // Large-header mirror of the keyboard variants
                // (see retry chain): fixedBars caps the top bar
                // at 26% of height, so a taller header (large
                // title + search + segmented control, or a
                // translucent one that detects small) polluted
                // every variant above; none excluded past 16%.
                (max(bars.top, Int(Double(height) * 0.36)), bars.bottom),
                (max(bars.top, Int(Double(height) * 0.36)),
                 max(bars.bottom, Int(Double(height) * 0.36))),
                // Half-screen sheet variants (see retry chain):
                // a bottom sheet / top modal covering ~50% of
                // the screen, identical in both shots while
                // content scrolls in the exposed half, polluted
                // every variant above (max exclusion 36%).
                (bars.top, max(bars.bottom, Int(Double(height) * 0.50))),
                (max(bars.top, Int(Double(height) * 0.16)),
                 max(bars.bottom, Int(Double(height) * 0.50))),
                (max(bars.top, Int(Double(height) * 0.50)), bars.bottom),
                (max(bars.top, Int(Double(height) * 0.50)),
                 max(bars.bottom, Int(Double(height) * 0.125))),
                // Big exclusion one end + over-detected bar at
                // the other (see retry chain): the variants above
                // keep the over-detected bar, capping the
                // reachable shift and starving the band.
                (max(bars.top, Int(Double(height) * 0.36)),
                 min(bars.bottom, Int(Double(height) * 0.09))),
                (min(bars.top, Int(Double(height) * 0.16)),
                 max(bars.bottom, Int(Double(height) * 0.50))),
                (max(bars.top, Int(Double(height) * 0.50)),
                 min(bars.bottom, Int(Double(height) * 0.09))),
                (0, 0),
            ]
            var seenVariants = Set<String>()
            for variant in variants
            where (variant.top != baseBars.top || variant.bottom != baseBars.bottom)
                && seenVariants.insert("\(variant.top),\(variant.bottom)").inserted {
                let extra = attempt(variant, relaxed: true, bestEffort: true)
                let penalty = max(0, Double((variant.top + variant.bottom)
                    - (baseBars.top + baseBars.bottom)) / Double(height)) * 6
                for peak in extra.peaks {
                    let adjusted = (shift: peak.shift, score: peak.score + penalty)
                    if let i = merged.firstIndex(where: { abs($0.shift - adjusted.shift) < max(18, height / 110) }) {
                        if adjusted.score < merged[i].score { merged[i] = adjusted }
                    } else {
                        merged.append(adjusted)
                    }
                }
                // Early stop: once a variant has produced a strong
                // peak (≤3, well under every reliability bar), the
                // DP already has a trustworthy candidate; running
                // the remaining bar variants only adds alias peaks
                // at a full coarse scan each (up to 11 scans per
                // weak pair). Weak pairs with no strong peak still
                // run every variant exactly as before.
                // Threshold 1.5, not 3: white-list alias peaks
                // score 2.5-3.5, so stopping at <=3 could lock in
                // an alias before the variant that finds the true
                // peak (~0-1.5) ever ran.
                if let best = merged.map(\.score).min(), best <= 1.5 { break }
            }
            merged.sort { $0.score < $1.score }
            // Prune to distinct peaks before taking 16: a variant
            // peak replacing a merged one can land within the
            // separation of another merged peak (simulated: 118
            // replacing 100 next to 130, separation 26), so the
            // prefix held two near-duplicate candidates and a
            // genuinely distinct peak further down was crowded
            // out of the DP pool.
            let separation = max(18, height / 110)
            var peaks: [(shift: Int, score: Double)] = []
            for peak in merged
            where !peaks.contains(where: { abs($0.shift - peak.shift) < separation }) {
                peaks.append(peak)
                if peaks.count == 16 { break }
            }
            // The greedy shift must stay a DP candidate (same guard
            // as attemptShift): sixteen lower-scoring variant alias
            // peaks could push it out of the prefix, and DP then
            // chose among aliases only (simulated: base peak at
            // score 7 dropped behind 16 variant peaks at 1.0-2.5).
            if let shift = base.shift,
               !peaks.contains(where: { $0.shift == shift }),
               let own = merged.first(where: { $0.shift == shift }) {
                // Append while the pool has room: replacing the
                // last peak unconditionally threw away a distinct
                // DP candidate even when only a handful were in
                // the pool (simulated: 5 peaks + greedy became 5,
                // not 6). Only a full pool trades its weakest
                // candidate for the greedy shift.
                if peaks.count < 16 {
                    peaks.append(own)
                } else if !peaks.isEmpty {
                    peaks[peaks.count - 1] = own
                }
                peaks.sort { $0.score < $1.score }
            }
            return ShiftCandidates(shift: base.shift, peaks: peaks)
        }
        let first = attempt(bars, relaxed: relaxed, bestEffort: bestEffort)
        if first.shift != nil { return mergedWeak(first, baseBars: bars) }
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
            let retry = attempt(expanded, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: expanded) }
        }
        // Opposite failure: the bottom bar is over-detected (white list
        // rows above the tab bar look identical), which shrinks the
        // reachable shift range below the true scroll step and breaks
        // the seam (measured: bottom 473 capped shift at 1928, true
        // shift 2092, seam stacked with repeated chrome). Retry with
        // the bottom exclusion capped at a plausible tab-bar height.
        let shrunk = (top: bars.top,
                      bottom: min(bars.bottom, Int(Double(height) * 0.09)))
        if shrunk.bottom != bars.bottom {
            let retry = attempt(shrunk, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: shrunk) }
        }
        // Mirror failure at the top, previously missing: a blank band
        // under the header that is identical in both shots (white
        // page top, empty chat area) extends the detected top bar
        // deep into the content (synthetic: chrome 300 + blank band
        // detected as top 745 on a 2868 shot), which caps the
        // reachable shift below the true scroll step and the seam
        // breaks or lands on an alias. Retry with the top exclusion
        // capped at a plausible chrome height; same reliability bar.
        let shrunkTop = (top: min(bars.top, Int(Double(height) * 0.16)),
                         bottom: bars.bottom)
        if shrunkTop.top != bars.top {
            let retry = attempt(shrunkTop, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: shrunkTop) }
        }
        // Both ends over-detected at once (blank bands under the
        // header AND above the tab bar): each single-side shrink
        // above still caps the reachable shift below the true step
        // (synthetic 2868 shot, bars 745/473: single shrinks reach
        // 1763/1835, combined reaches 2050). Retry both capped.
        let shrunkBoth = (top: min(bars.top, Int(Double(height) * 0.16)),
                          bottom: min(bars.bottom, Int(Double(height) * 0.09)))
        if shrunkBoth.top != bars.top || shrunkBoth.bottom != bars.bottom {
            let retry = attempt(shrunkBoth, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: shrunkBoth) }
        }
        // Single-side expansion: expanding both ends can shrink the
        // scoring band below usable detail when only one end is
        // translucent chrome and the other is real content.
        let expandedTop = (top: max(bars.top, Int(Double(height) * 0.16)),
                           bottom: bars.bottom)
        if expandedTop.top != bars.top {
            let retry = attempt(expandedTop, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: expandedTop) }
        }
        let expandedBottom = (top: bars.top,
                              bottom: max(bars.bottom, Int(Double(height) * 0.125)))
        if expandedBottom.bottom != bars.bottom {
            let retry = attempt(expandedBottom, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: expandedBottom) }
        }
        // Minimum-chrome variants: a translucent tab bar over a
        // scrolling list detects as bottom=0, so overlay rows
        // pollute the scoring band and the true peak scores ~20.
        // The 12.5% expansion above excludes them but also caps
        // the reachable shift below a large scroll step (synthetic
        // 2868 shot, chrome 300/240, shift 2100: expanded caps at
        // 2043, a 9% bottom floor reaches 2143 and the true peak
        // scores 0). Same for a translucent header at 10%.
        let minBottom = (top: bars.top,
                         bottom: max(bars.bottom, Int(Double(height) * 0.09)))
        if minBottom.bottom != bars.bottom {
            let retry = attempt(minBottom, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: minBottom) }
        }
        let minTop = (top: max(bars.top, Int(Double(height) * 0.10)),
                      bottom: bars.bottom)
        if minTop.top != bars.top {
            let retry = attempt(minTop, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: minTop) }
        }
        let minBoth = (top: max(bars.top, Int(Double(height) * 0.10)),
                       bottom: max(bars.bottom, Int(Double(height) * 0.09)))
        if minBoth.top != bars.top || minBoth.bottom != bars.bottom {
            let retry = attempt(minBoth, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: minBoth) }
        }
        // Keyboard-up screenshots: the keyboard is ~35% of the
        // height and identical in both shots, but fixedBars caps
        // the bottom bar at 18%, so keyboard rows pollute the
        // scoring band and every shift fails (synthetic 2868
        // shot, 1000px keyboard: shifts 300-1200 all nil at the
        // capped exclusion, all exact with a 36% bottom
        // exclusion; unrelated keyboard shots still nil).
        let keyboardBottom = (top: bars.top,
                              bottom: max(bars.bottom, Int(Double(height) * 0.36)))
        if keyboardBottom.bottom != bars.bottom {
            let retry = attempt(keyboardBottom, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: keyboardBottom) }
        }
        // Keyboard AND header trouble at once (chat app, keyboard
        // up, translucent nav bar): every single-side variant
        // above leaves one polluter in the scoring band — the
        // keyboard variant keeps the blurred header rows, the
        // expanded-header variant keeps keyboard rows on the
        // first frame's side (band arithmetic, 2868 shot, header
        // 300, keyboard 1000, shift 600: existing variants carry
        // 300-784 polluted rows, the combined exclusion carries
        // 0). Same for an over-detected top bar with the keyboard
        // up: keyboard-only caps the reachable shift at 989 for a
        // 1200 step, shrunk-top+keyboard reaches 1276 clean.
        // Duplicate variants hit the attempt cache, so the extra
        // entries cost nothing when they coincide with a pass
        // already run.
        let keyboardVariants: [(top: Int, bottom: Int)] = [
            (max(bars.top, Int(Double(height) * 0.16)),
             max(bars.bottom, Int(Double(height) * 0.36))),
            (max(bars.top, Int(Double(height) * 0.10)),
             max(bars.bottom, Int(Double(height) * 0.36))),
            (min(bars.top, Int(Double(height) * 0.16)),
             max(bars.bottom, Int(Double(height) * 0.36))),
        ]
        for variant in keyboardVariants
        where variant.top != bars.top || variant.bottom != bars.bottom {
            let retry = attempt(variant, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: variant) }
        }
        // Large header, the mirror image of the keyboard case
        // that was missing: fixedBars caps the detected top bar
        // at 26% of height and every variant above excludes at
        // most 16% at the top, so a header taller than that
        // (large title + search + segmented control stacking
        // past a quarter of the screen, or a translucent one
        // that detects small while content scrolls behind it)
        // left its lower rows polluting the scoring band on
        // every pass. Synthetic 2868 shot, 1000px header, 240px
        // tab bar, shift 600: existing variants' true peak
        // scores 7.9-20 (polluted detail also fails the matched
        // gate), a 36% top exclusion scores 0.00 exact, and
        // unrelated shots still score 38+ there. The combo
        // covers large header + keyboard together.
        let largeHeaderVariants: [(top: Int, bottom: Int)] = [
            (max(bars.top, Int(Double(height) * 0.36)), bars.bottom),
            (max(bars.top, Int(Double(height) * 0.36)),
             max(bars.bottom, Int(Double(height) * 0.36))),
        ]
        for variant in largeHeaderVariants
        where variant.top != bars.top || variant.bottom != bars.bottom {
            let retry = attempt(variant, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: variant) }
        }
        // Half-screen sheet, the next size up from keyboard /
        // large header: a bottom sheet (share sheet, comment
        // panel, map card) or top modal covering ~50% of the
        // screen is identical in both shots while content
        // scrolls in the exposed half. fixedBars caps the
        // bottom bar at 18% and every variant above excludes
        // at most 36%, so sheet rows polluted the scoring band
        // on every pass (synthetic 2868 shot, header 300,
        // 1400px bottom sheet, shift 600: existing variants'
        // true peak scores 13-29, a 50% bottom exclusion
        // scores 0.00 exact over a 375-row band, unrelated
        // shots still score 30+ there; mirrored at the top).
        // Reachable shift shrinks (873 at 2868 tall), so this
        // only rescues the small/medium steps a sheet leaves
        // visible — exactly the scrolls users make behind one.
        let sheetVariants: [(top: Int, bottom: Int)] = [
            (bars.top, max(bars.bottom, Int(Double(height) * 0.50))),
            (max(bars.top, Int(Double(height) * 0.16)),
             max(bars.bottom, Int(Double(height) * 0.50))),
            (max(bars.top, Int(Double(height) * 0.50)), bars.bottom),
            (max(bars.top, Int(Double(height) * 0.50)),
             max(bars.bottom, Int(Double(height) * 0.125))),
        ]
        for variant in sheetVariants
        where variant.top != bars.top || variant.bottom != bars.bottom {
            let retry = attempt(variant, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: variant) }
        }
        // Big exclusion at one end AND an over-detected bar at
        // the other: every variant above keeps the over-detected
        // bar, so the reachable shift stays capped and the band
        // starves (band arithmetic, 2868 shot: 36% header +
        // bottom over-detected at 473 caps shift at 1261, the
        // shrunk-bottom combo reaches 1476 with a 878-row band
        // at shift 700 vs 663; 50% bottom sheet + top
        // over-detected at 745 caps at 587 with an 89-row band
        // at shift 600, shrunk-top reaches 874 / 376 rows;
        // mirrored at the top). Same reliability bar.
        let comboVariants: [(top: Int, bottom: Int)] = [
            (max(bars.top, Int(Double(height) * 0.36)),
             min(bars.bottom, Int(Double(height) * 0.09))),
            (min(bars.top, Int(Double(height) * 0.16)),
             max(bars.bottom, Int(Double(height) * 0.50))),
            (max(bars.top, Int(Double(height) * 0.50)),
             min(bars.bottom, Int(Double(height) * 0.09))),
        ]
        for variant in comboVariants
        where variant.top != bars.top || variant.bottom != bars.bottom {
            let retry = attempt(variant, relaxed: relaxed, bestEffort: bestEffort)
            if retry.shift != nil { return mergedWeak(retry, baseBars: variant) }
        }
        // Recording last resort: bar detection itself can be the
        // failure (translucent chrome over a light list reads as
        // content, or white rows read as chrome). A broken seam here
        // falls into segment-join, which reuses the previous scroll
        // step and repeats a chunk at the tail. One no-exclusion
        // best-effort pass finds the true peak far more often than
        // the reused step does. Screenshot batches keep the strict
        // bar so unrelated shots still break into segments.
        if bestEffort {
            let last = attempt((top: 0, bottom: 0), relaxed: true, bestEffort: true)
            return mergedWeak(last, baseBars: (top: 0, bottom: 0))
        }
        return ShiftCandidates(shift: nil, peaks: first.peaks)
    }

    private static func attemptShift(_ a: Signature, _ b: Signature,
                                     bars: (top: Int, bottom: Int),
                                     columns: (left: Int, right: Int) = (0, 0),
                                     relaxed: Bool = false,
                                     bestEffort: Bool = false) -> ShiftCandidates {
        let height = a.height
        let minBand = max(64, height / 28)
        // The visible content overlap must leave a usable band between the
        // fixed header of the second shot and the fixed footer of the first.
        let maxShift = height - bars.top - bars.bottom - minBand
        // Small screenshot scrolls (a few text lines) are real
        // shifts; the old floor (35px on a 2868-tall shot) made
        // them unmatchable and broke the batch into segments.
        // Even the 17px floor left 2-15px scrolls unmatched: the
        // true peak sat below the search range, the best in-range
        // peak was an alias the reliability gate rightly rejected,
        // and the batch broke. Synthetic regression (2868-tall
        // varied/hue lists): floor 2 hits 2-15px exactly, static
        // pairs still return 0 via sameScore, unrelated pairs
        // still return nil. Floor 1 (build87): a 1px scroll was
        // still unmatched at floor 2; synthetic 1px shifts on
        // three seeds hit exactly at floor 1, static still 0,
        // unrelated still nil.
        let minShift = bestEffort ? 0 : 1
        guard maxShift > minShift else { return ShiftCandidates(shift: nil, peaks: []) }

        // Sampling steps scale past phone heights: two manually
        // picked long images (e.g. 1320x20000) made the coarse pass
        // score ~9500 shifts over ~2400 sampled rows each (~1.3B
        // samples, a multi-minute hang) and refinement another
        // ~150M. Phone heights (<=3200) keep the exact old steps,
        // so screenshot/recording matching is unchanged; tall
        // images sample sparser (synthetic 20000-tall periodic
        // list: true peak still wins at rowStep 14/28, ops drop
        // ~14x).
        let sameStep = height <= 3200 ? 2 : max(2, height / 700)
        let coarseStep = height <= 3200 ? 4 : max(4, height / 350)
        let refinedStep = height <= 3200 ? 1 : max(1, height / 1400)
        let sameScore = score(a, b, shift: 0, bars: bars, columns: columns, rowStep: sameStep, detail: false)?.value
        if let sameScore, sameScore < 0.8, !bestEffort {
            return ShiftCandidates(shift: 0, peaks: [(0, sameScore)])
        }

        // Evidence penalty (recording only), applied to the coarse
        // ranking too: seed selection on raw scores let short-band
        // alias peaks crowd the true peak out of the seed list
        // before refinement ever scored it. Coefficient 5 (was
        // 1.5, refined only): synthetic periodic-list sequences
        // with per-frame noise + a changed block went 0/28 exact
        // DP shifts at 1.5-4 to 11/28 at 5, while varied-content
        // large-step sequences stayed 24/24 at every coefficient.
        let maxBand = max(1, height - bars.top - bars.bottom - minShift)
        func evidencePenalty(bandHeight: Int) -> Double {
            bestEffort ? 5.0 * (1 - Double(bandHeight) / Double(maxBand)) : 0
        }
        var coarse: [(score: Double, shift: Int)] = []
        coarse.reserveCapacity((maxShift - minShift) / 2 + 1)
        for shift in stride(from: minShift, through: maxShift, by: 2) {
            if let result = score(a, b, shift: shift, bars: bars, columns: columns, rowStep: coarseStep, columnStep: 2, detail: false) {
                coarse.append((result.value
                    + evidencePenalty(bandHeight: result.bandHeight), shift))
            }
        }
        coarse.sort { $0.score < $1.score }

        let peakSeparation = max(18, height / 110)
        var seeds: [Int] = []
        for candidate in coarse where !seeds.contains(where: { abs($0 - candidate.shift) < peakSeparation }) {
            seeds.append(candidate.shift)
            if seeds.count == 16 { break }
        }

        var refined: [(score: Double, shift: Int)] = []
        // A larger shift is scored over a shorter band, so on
        // periodic-row lists an alias peak one period further out
        // averages over fewer rows, dodges the mismatches the true
        // peak includes, and scores *below* the true peak. Charge
        // for the missing band fraction (see coarse ranking above)
        // so peaks compete on comparable evidence. Screenshot
        // batches keep raw scores: their reliability gate already
        // rejects ambiguous aliases instead of committing to one.
        // Detail counting deferred: the score value is identical
        // with detail off, and only distinct peaks (<=16) plus the
        // best need detailRatio/matched, so counting detail for
        // all ~144 refined shifts was dead work in the inner
        // loop. Peak selection below re-scores lazily in score
        // order; simulated equivalence vs the eager version:
        // 5000 random refined lists, identical peaks, ~24 detail
        // re-scores instead of 144.
        for seed in seeds {
            for shift in max(minShift, seed - 4)...min(maxShift, seed + 4) {
                if let result = score(a, b, shift: shift, bars: bars, columns: columns, rowStep: refinedStep, detail: false) {
                    refined.append((result.value
                        + evidencePenalty(bandHeight: result.bandHeight), shift))
                }
            }
        }
        refined.sort { $0.score < $1.score }
        guard let bestRefined = refined.first else { return ShiftCandidates(shift: nil, peaks: []) }
        var detailCache: [Int: (detailRatio: Double, matched: Double)] = [:]
        func detail(for shift: Int) -> (detailRatio: Double, matched: Double) {
            if let cached = detailCache[shift] { return cached }
            let result = score(a, b, shift: shift, bars: bars, columns: columns, rowStep: refinedStep)
            let value = (detailRatio: result?.detailRatio ?? 0,
                         matched: result?.matchedDetailRatio ?? 0)
            detailCache[shift] = value
            return value
        }
        let bestDetail = detail(for: bestRefined.shift)
        let best = (score: bestRefined.score, shift: bestRefined.shift,
                    detailRatio: bestDetail.detailRatio, matched: bestDetail.matched)
        // Distinct candidate peaks for sequence-level selection.
        var peaks: [(shift: Int, score: Double)] = []
        for candidate in refined
        where !peaks.contains(where: { abs($0.shift - candidate.shift) < peakSeparation }) {
            guard detail(for: candidate.shift).detailRatio > 0.003 else { continue }
            peaks.append((candidate.shift, candidate.score))
            // 16 candidates (was 12): on periodic lists a dozen
            // alias peaks can fill the list ahead of the true
            // peak; DP cost at 16 states/layer is still trivial.
            if peaks.count == 16 { break }
        }
        // The greedy best must always be a DP candidate: the detail
        // filter above can drop it on low-detail frames, leaving DP
        // to choose among strictly worse alias peaks.
        if !peaks.contains(where: { abs($0.shift - best.shift) < peakSeparation }) {
            peaks.append((best.shift, best.score))
            peaks.sort { $0.score < $1.score }
        }
        // Low-detail frames (blank/white page scrolling): every
        // distinct peak fails the detail filter, so the pool above
        // collapses to the greedy peak alone and sequence DP has
        // nothing to choose between — yet those are exactly the
        // pairs where scores tie across alias shifts and velocity
        // continuity is the only signal that can pick the true
        // step (simulated: greedy alternated 580/820 alias peaks
        // on tied scores, DP over the full pool held the true
        // 700 every pair). Refill the pool from the refined list
        // regardless of detail; recording only, screenshot batches
        // keep the strict pool (their shift never reads peaks).
        if bestEffort, peaks.count <= 1 {
            var refill: [(shift: Int, score: Double)] = []
            for candidate in refined
            where !refill.contains(where: { abs($0.shift - candidate.shift) < peakSeparation }) {
                refill.append((candidate.shift, candidate.score))
                if refill.count == 16 { break }
            }
            if refill.count > peaks.count { peaks = refill }
        }
        // Static means really static: loadFrames already drops
        // near-duplicates at a 1.2 mean-diff bar, and a slow
        // 30px scroll on a white list scores same-y around
        // 1.5-2.5. The old 2.5 bar called that static, returned
        // shift 0, and silently ate the scroll step every pair.
        if bestEffort, let sameScore, sameScore < 1.2 {
            // Identical frames on a periodic-row list also match
            // perfectly at alias shifts (one row period apart), and
            // DP continuity alone preferred a smooth alias over the
            // true static 0, repeating a whole chunk at the tail
            // (synthetic periodic sequence: tail picked 960/960
            // instead of 0/0). sameScore near zero is direct
            // evidence the frames did not move, so discount the
            // zero peak in proportion to how static they are; the
            // discount fades to nothing at the 1.2 threshold, where
            // a slow scroll is still possible. Applies whether the
            // zero peak came from the refined list or is added here.
            let discounted = sameScore - max(0, 1.2 - sameScore) * 4
            for index in peaks.indices where peaks[index].shift == 0 {
                peaks[index].score = min(peaks[index].score, discounted)
            }
            if !peaks.contains(where: { $0.shift == 0 }) {
                peaks.append((0, discounted))
            }
            peaks.sort { $0.score < $1.score }
        }
        let second = refined.first(where: { abs($0.shift - best.shift) >= peakSeparation })?.score
            ?? .greatestFiniteMagnitude
        let margin = second - best.score
        // A low overall score alone is not proof on white-dominant
        // periodic lists: when the true shift is beyond the
        // reachable range (scroll step too large for the chrome
        // exclusion) or the shots are unrelated, an alias peak one
        // row-period away scores 3-4 with a clear margin, because
        // white matches white. Its detail samples still disagree
        // ~20% of the time, while a true peak aligns ~all of them
        // (synthetic regression: alias/unrelated matched ratio
        // 0.76-0.82, true peaks 0.99+ even at JPEG q40; a pair
        // with a changed block scores >4.5 overall, so gating
        // only sub-4.5 peaks leaves those untouched). Rejecting
        // the alias also lets the bar-variant retries run, which
        // found the true peak in the large-step case.
        // The gate now extends to sub-9 peaks (build84 synthetic
        // regression, 2868-tall periodic list): beyond-reach alias
        // scored 5.11 with matched 0.40 and unrelated shots 3.64 /
        // 0.46, while a true peak with a 150px changed block scored
        // 5.20 with matched 0.98 — the changed block's interior has
        // no edges, so detail alignment stays near-perfect. An
        // alias in the 4.5-9 band with a big margin previously
        // passed the first reliability clause ungated. Peaks at 9+
        // stay ungated: JPEG true peaks (9.1 measured) and large
        // changed regions (300px block: 10.8 / matched 0.81) live
        // there and are guarded by the separation clause instead.
        let detailAligned = best.score >= 9.0
            || (best.score >= 4.5 ? best.matched >= 0.85
                                  : best.matched >= 0.88)
        let reliable = detailAligned
            && ((best.score < 9.0 && best.detailRatio > 0.012
                        && (margin > 2.2 || second > best.score * 1.35 + 0.8))
            || (best.score < 4.5 && best.detailRatio > 0.008 && margin > 1.0)
            || (relaxed && best.score < 7.0 && best.detailRatio > 0.01
                && margin > 0.8 && best.matched >= 0.85)
            // JPEG screenshots score higher at the true peak (measured
            // 9.1) while false peaks sit at 26+; a huge separation is
            // reliable even above the absolute score bar.
            || (best.score < 12.0 && best.detailRatio > 0.012
                && second > best.score * 1.8))
        if reliable { return ShiftCandidates(shift: best.shift, peaks: peaks) }
        // Recording sequence: frames are known consecutive scroll steps,
        // so the best-scoring peak is the shift even when repeated rows
        // make the margin small. Rejecting it breaks the chain and the
        // segment logic used to drop the top of the page. A wrong-by-
        // one-row peak costs one row; a break costs whole screens.
        if bestEffort, let sameScore, sameScore < 1.2 {
            // Static tail frame: greedy callers must get 0, not an
            // alias row peak (that repeats a chunk at the tail).
            // Peaks still carry the alternatives for sequence DP.
            return ShiftCandidates(shift: 0, peaks: peaks)
        }
        if bestEffort, best.detailRatio > 0.003 {
            return ShiftCandidates(shift: best.shift, peaks: peaks)
        }
        return ShiftCandidates(shift: nil, peaks: peaks)
    }

    /// Recording sequence selection: dynamic programming over each
    /// pair's candidate peaks. Cost is the match score plus a velocity
    /// continuity term, 1.5·|log((shift+40)/(prev+40))| — scroll steps
    /// change smoothly frame to frame, so an alias peak one repeated
    /// row away loses to the true peak even when their scores tie.
    /// Second-order states (prev, current) also penalise acceleration
    /// changes: a flick decelerates smoothly, it does not jump one
    /// row faster then one row slower. On synthetic alias-tie
    /// sequences this raised exact-shift accuracy 38.5% -> 43.9%
    /// over the first-order DP. Greedy per-pair picking cannot use
    /// any of this information.
    private static func sequenceShifts(_ candidates: [[(shift: Int, score: Double)]]) -> [Int]? {
        guard !candidates.isEmpty, candidates.allSatisfy({ !$0.isEmpty }) else { return nil }
        // Soft-cap each pair's score contribution: a blurred /
        // transition pair where every peak scores 18+ is nearly
        // uninformative, yet uncapped it dominates the DP cost and
        // forces continuity sacrifices on the clean pairs around
        // it. Above 14 the score still counts, at quarter weight,
        // so a genuinely separated peak keeps its advantage.
        func capped(_ score: Double) -> Double {
            score <= 14 ? score : 14 + (score - 14) * 0.25
        }
        func continuity(_ shift: Int, _ prev: Int) -> Double {
            // Cap both directions at 2. Decelerating (incl.
            // stopping at the tail) is natural; uncapped, the
            // penalty made DP pick an alias row peak over a true
            // static 0 and repeat the tail. The mirror case was
            // just as real: a recording that starts static and
            // then scrolls (0 -> 700) paid 4.4 uncapped, so DP
            // preferred a small alias step for the first real
            // scroll pair (or a nonzero alias for the static
            // pair) and the head of the long image repeated or
            // skipped a chunk. Synthetic DP regression (periodic
            // alias peaks, 400 seeds/scenario): capping both
            // ways raised startup-sequence exact shifts
            // 429/2000 -> 578/2000 (178 -> 273 with alias peaks
            // systematically scoring 0.8 better), while flick,
            // constant, slow-ramp and tail sequences were
            // unchanged — gradual speed changes never reach the
            // cap, and a capped 2 still breaks score ties toward
            // the smooth path.
            min(1.5 * abs(log(Double(shift + 40) / Double(prev + 40))), 2.0)
        }
        if candidates.count == 1 {
            return [candidates[0].min(by: { $0.score < $1.score })!.shift]
        }
        // State: (index into candidates[i-1], index into candidates[i]).
        var costs: [Int: Double] = [:]
        for (prevIndex, prev) in candidates[0].enumerated() {
            for (index, candidate) in candidates[1].enumerated() {
                costs[prevIndex * 64 + index] = capped(prev.score) + capped(candidate.score)
                    + continuity(candidate.shift, prev.shift)
            }
        }
        var backs: [[Int: Int]] = []
        if candidates.count > 2 {
            for layer in 2..<candidates.count {
                var nextCosts: [Int: Double] = [:]
                var nextBack: [Int: Int] = [:]
                for (prevIndex, prev) in candidates[layer - 1].enumerated() {
                    for (index, candidate) in candidates[layer].enumerated() {
                        var bestCost = Double.greatestFiniteMagnitude
                        var bestPrevPrev = 0
                        for (prevPrevIndex, prevPrev) in candidates[layer - 2].enumerated() {
                            guard let base = costs[prevPrevIndex * 64 + prevIndex] else { continue }
                            let accel = 0.9 * abs(
                                log(Double(candidate.shift + 40) / Double(prev.shift + 40))
                                - log(Double(prev.shift + 40) / Double(prevPrev.shift + 40)))
                            let cost = base + capped(candidate.score)
                                + continuity(candidate.shift, prev.shift)
                                + min(accel, 2.5)
                            if cost < bestCost {
                                bestCost = cost
                                bestPrevPrev = prevPrevIndex
                            }
                        }
                        nextCosts[prevIndex * 64 + index] = bestCost
                        nextBack[prevIndex * 64 + index] = bestPrevPrev
                    }
                }
                costs = nextCosts
                backs.append(nextBack)
            }
        }
        guard let bestState = costs.min(by: { $0.value < $1.value })?.key else { return nil }
        var prevIndex = bestState / 64
        var index = bestState % 64
        var shifts = [candidates[candidates.count - 1][index].shift,
                      candidates[candidates.count - 2][prevIndex].shift]
        for layer in stride(from: backs.count - 1, through: 0, by: -1) {
            let prevPrevIndex = backs[layer][prevIndex * 64 + index] ?? 0
            shifts.append(candidates[layer][prevPrevIndex].shift)
            index = prevIndex
            prevIndex = prevPrevIndex
        }
        return shifts.reversed()
    }

    /// Detects fixed top/bottom bars: rows that are (nearly) identical at the
    /// same y in both screenshots. Brief differing runs (particles, clocks)
    /// inside a bar are tolerated; a sustained differing run ends the bar.
    private static func fixedBars(_ a: Signature, _ b: Signature,
                                  columns: (left: Int, right: Int) = (0, 0)) -> (top: Int, bottom: Int) {
        let height = a.height
        // Exclude fixed side columns from the row mean: a rail
        // identical at the same x dilutes every content row's
        // diff (34 of 112 columns at zero), so light content
        // rows under the header (mean diff 6) read as 4.2 —
        // under the 5.0 bar threshold — and the detected top
        // bar extended through content to the 26% cap, capping
        // the reachable shift for no reason. Excluding the
        // rail, the same rows read 6.0 and the bar stops at
        // the real header.
        var xLo = min(max(0, columns.left), a.width)
        var xHi = max(xLo, a.width - max(0, columns.right))
        if xHi - xLo < 16 { xLo = 0; xHi = a.width }
        var rowDiff = [Double](repeating: 0, count: height)
        for y in 0..<height {
            let row = y * a.width
            var total = 0
            // Per-channel diff, not gray: hue-only content rows
            // (coloured avatars/icons with identical mean gray)
            // read as identical in gray, so the detected bar
            // extended deep into content and capped the reachable
            // shift (synthetic: chrome 300 + hue band detected as
            // top 745 in gray, 314 in RGB).
            // Every-other-column sampling, same as optimalSeam:
            // bar detection only needs the row mean, and the
            // full-width pass ran once per pair per variant
            // chain. Synthetic chrome cases (2868/2400/1920,
            // bars 0...450): detected bars identical or within
            // 1 row of the full-width pass.
            var sampled = 0
            for x in stride(from: xLo, to: xHi, by: 2) {
                let ai = (row + x) * 3
                total += abs(Int(a.rgb[ai]) - Int(b.rgb[ai]))
                    + abs(Int(a.rgb[ai + 1]) - Int(b.rgb[ai + 1]))
                    + abs(Int(a.rgb[ai + 2]) - Int(b.rgb[ai + 2]))
                sampled += 1
            }
            rowDiff[y] = Double(total) / Double(max(1, sampled) * 3)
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
        var topFound = false
        var bad = 0
        for y in 0..<Int(Double(height) * 0.26) {
            if diff(at: y) < 5.0 {
                top = y
                topFound = true
                bad = 0
            } else {
                bad += 1
                // A bar must start at the edge: without this break a
                // lone identical blank band deep in the content (both
                // shots white there) was accepted as the top bar and
                // excluded ~640 content rows from matching.
                if bad > badLimit { break }
            }
        }
        var bottom = 0
        var bottomFound = false
        bad = 0
        for y in stride(from: height - 1, through: Int(Double(height) * 0.82), by: -1) {
            if diff(at: y) < 5.0 {
                bottom = height - 1 - y
                bottomFound = true
                bad = 0
            } else {
                bad += 1
                if bad > badLimit { break }
            }
        }
        // Margin only extends a detected bar. Adding it when no bar
        // was found excluded real content rows at both ends and
        // shrank the reachable shift range for no reason.
        let margin = max(12, height / 120)
        return (topFound ? min(Int(Double(height) * 0.26), top + margin) : 0,
                bottomFound ? min(Int(Double(height) * 0.18), bottom + margin) : 0)
    }

    /// Detects fixed left/right columns: columns that are
    /// (nearly) identical at the same x in both screenshots —
    /// a sidebar / nav rail / split-view panel beside scrolling
    /// content. Mirror of fixedBars rotated 90 degrees: the
    /// column must start at the edge, brief differing runs
    /// (a badge, a clock) are tolerated, a sustained differing
    /// run ends it. Only a substantial rail counts (>= ~8% of
    /// the signature width): ordinary white margins detect as
    /// a few identical columns too, and excluding those would
    /// shift every score for no benefit, so below the floor
    /// the pair scores exactly as before.
    private static func fixedColumns(_ a: Signature, _ b: Signature) -> (left: Int, right: Int) {
        let width = a.width
        let height = a.height
        guard width >= 32, height > 0 else { return (0, 0) }
        var columnDiff = [Double](repeating: 0, count: width)
        // Sample rows: a rail is identical down its whole
        // height, content columns differ on most rows; every
        // fourth row separates them (synthetic rail cases:
        // rail columns 0.0, first content columns 55+).
        let rowStep = max(1, height / 720)
        var sampledRows = 0
        for y in stride(from: 0, to: height, by: rowStep) {
            let row = y * width
            for x in 0..<width {
                let i = (row + x) * 3
                columnDiff[x] += Double(abs(Int(a.rgb[i]) - Int(b.rgb[i]))
                    + abs(Int(a.rgb[i + 1]) - Int(b.rgb[i + 1]))
                    + abs(Int(a.rgb[i + 2]) - Int(b.rgb[i + 2])))
            }
            sampledRows += 1
        }
        for x in 0..<width {
            columnDiff[x] /= Double(max(1, sampledRows) * 3)
        }
        // Smooth over ~5 columns so one differing icon column
        // does not break the rail.
        var smoothed = [Double](repeating: 0, count: width)
        for x in 0..<width {
            let lo = max(0, x - 2), hi = min(width, x + 3)
            smoothed[x] = columnDiff[lo..<hi].reduce(0, +) / Double(hi - lo)
        }
        let cap = Int(Double(width) * 0.35)
        let badLimit = max(3, width / 32)
        var left = 0
        var leftFound = false
        var bad = 0
        for x in 0..<cap {
            if smoothed[x] < 5.0 {
                left = x + 1
                leftFound = true
                bad = 0
            } else {
                bad += 1
                if bad > badLimit { break }
            }
        }
        var right = 0
        var rightFound = false
        bad = 0
        for x in stride(from: width - 1, through: width - cap, by: -1) {
            if smoothed[x] < 5.0 {
                right = width - x
                rightFound = true
                bad = 0
            } else {
                bad += 1
                if bad > badLimit { break }
            }
        }
        let margin = max(2, width / 56)
        let floor = max(6, width / 14)
        var resultLeft = leftFound ? min(cap, left + margin) : 0
        var resultRight = rightFound ? min(cap, right + margin) : 0
        if resultLeft < floor { resultLeft = 0 }
        if resultRight < floor { resultRight = 0 }
        // Never score a sliver, but do not throw the rail
        // detection away either: returning (0, 0) when both
        // margins hit the cap (112-wide signature, 39+39
        // columns of identical white margin around a centred
        // content column) put the margins back into every
        // score, diluting detailRatio by the margin fraction
        // (content detail 0.03 read as 0.0091, under the
        // reliability bars) on exactly the centred-column
        // shots rail exclusion exists for. Clamp the two
        // exclusions proportionally instead, keeping at least
        // max(16, width/4) content columns: 16 is score()'s
        // own minimum band, below which it returns nil and
        // every variant fails on narrow images (40-wide
        // signature, 14+14 detected, 12 left). At phone
        // signature width the centred column (34) already
        // clears the floor and is scored on its own.
        let minContent = max(16, width / 4)
        let excess = (resultLeft + resultRight) - (width - minContent)
        if excess > 0 {
            let total = resultLeft + resultRight
            var cutLeft = Int((Double(excess) * Double(resultLeft)
                / Double(max(total, 1))).rounded())
            cutLeft = max(0, min(resultLeft, cutLeft))
            var cutRight = excess - cutLeft
            if cutRight > resultRight {
                cutRight = resultRight
                cutLeft = excess - cutRight
            }
            resultLeft -= cutLeft
            resultRight -= cutRight
        }
        return (resultLeft, resultRight)
    }

    struct Signature {
        /// Interleaved RGB, 3 bytes per sample pixel. Colour separates
        /// repeated list rows whose avatars/icons differ only in hue —
        /// in grayscale those rows alias to peaks one row apart and the
        /// seam lands a whole row off (measured on periodic-row lists:
        /// grayscale greedy missed most seams, RGB + sequence DP hit
        /// them; real screenshots unchanged 1278/1613/2093/1099).
        let rgb: [UInt8]
        let edges: [UInt8]
        let width: Int
        let height: Int
    }

    static func signature(_ image: CGImage) -> Signature? {
        // 112 samples across (was 96): avatar/icon columns survive
        // the horizontal squeeze better, which is what separates
        // repeated list rows. Cost is linear in width and the
        // coarse pass already strides rows.
        let sampleWidth = min(112, image.width)
        let sampleHeight = image.height
        var rgba = [UInt8](repeating: 0, count: sampleWidth * sampleHeight * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: sampleWidth, height: sampleHeight,
                                          bitsPerComponent: 8, bytesPerRow: sampleWidth * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .low
            // White ground first: the bitmap is premultiplied, so a
            // transparent pixel (manual pick with alpha) stored
            // RGB 0 and matched as black, while render() composites
            // the same slice over white — a transparent region and
            // a white region scored the capped tone 48 apart
            // instead of identical, and semi-transparent pixels
            // read far darker than the output they produce.
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: sampleWidth,
                                height: sampleHeight))
            // No flip transform: drawing the CGImage directly leaves the
            // bitmap rows in top-to-bottom image order. The previous
            // translate/scale flip stored every signature upside down, which
            // reversed the overlap relation and made real matches score as
            // unreliable.
            context.draw(image, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
            return true
        }
        guard drawn else { return nil }
        var rgb = [UInt8](repeating: 0, count: sampleWidth * sampleHeight * 3)
        for p in 0..<(sampleWidth * sampleHeight) {
            rgb[p * 3] = rgba[p * 4]
            rgb[p * 3 + 1] = rgba[p * 4 + 1]
            rgb[p * 3 + 2] = rgba[p * 4 + 2]
        }
        // Colour-aware edges: max per-channel gradient, not gray.
        // A red avatar next to a green one has identical mean-gray
        // (both 85), so the gray edge map saw no boundary at all
        // and those rows carried no detail weight in scoring —
        // exactly the hue-only rows RGB tone was added for.
        var edges = [UInt8](repeating: 0, count: sampleWidth * sampleHeight)
        for y in 1..<sampleHeight {
            let row = y * sampleWidth
            for x in 1..<sampleWidth {
                let p = row + x
                var dx = 0
                var dy = 0
                for c in 0..<3 {
                    dx = max(dx, abs(Int(rgb[p * 3 + c]) - Int(rgb[(p - 1) * 3 + c])))
                    dy = max(dy, abs(Int(rgb[p * 3 + c])
                        - Int(rgb[(p - sampleWidth) * 3 + c])))
                }
                edges[p] = UInt8(min(255, dx + dy))
            }
        }
        return Signature(rgb: rgb, edges: edges, width: sampleWidth, height: sampleHeight)
    }

    private static func score(_ a: Signature, _ b: Signature, shift: Int,
                              bars: (top: Int, bottom: Int),
                              columns: (left: Int, right: Int) = (0, 0),
                              rowStep: Int,
                              columnStep: Int = 1, detail: Bool = true) -> MatchScore? {
        let height = a.height
        let overlap = height - shift
        // b rows [lo, hi) are compared with a rows [lo + shift, hi + shift).
        // Both must stay clear of the fixed header (b side) and fixed footer
        // (either side), otherwise fixed chrome is matched against content.
        let lo = bars.top
        let hi = min(overlap, height - bars.bottom, height - bars.bottom - shift)
        guard hi - lo >= max(48, height / 32) else { return nil }
        // Fixed side columns are excluded like fixed bars: rail
        // rows compared at shifted y mismatch at the true shift
        // and pollute the score (see fixedColumns).
        let xLo = min(max(0, columns.left), a.width)
        let xHi = max(xLo, a.width - max(0, columns.right))
        guard xHi - xLo >= 16 else { return nil }
        // Integer form of the same score (exact algebra, no per-pixel
        // Double math or bounds checks): with e = min(edge, 64),
        // value = sum((10*tone + 7*gradient) * (16 + e)) / (10 * sum(16 + e)).
        // The coarse search runs this over ~1400 shifts per pair, so the
        // inner loop is the hot path for large batches.
        var total: Int64 = 0
        var weightSum: Int64 = 0
        var detailCount = 0
        var matchedDetail = 0
        var samples = 0
        a.rgb.withUnsafeBufferPointer { aRGB in
        b.rgb.withUnsafeBufferPointer { bRGB in
        a.edges.withUnsafeBufferPointer { aEdges in
        b.edges.withUnsafeBufferPointer { bEdges in
            for y in stride(from: lo, to: hi, by: rowStep) {
                let aRow = (y + shift) * a.width
                let bRow = y * b.width
                for x in stride(from: xLo, to: xHi, by: columnStep) {
                    let ai = aRow + x
                    let bi = bRow + x
                    let aEdge = Int(aEdges[ai])
                    let bEdge = Int(bEdges[bi])
                    let edge = max(aEdge, bEdge)
                    samples += 1
                    let weight = Int64(16 + min(edge, 64))
                    // Mean per-channel difference: hue-only differences
                    // (coloured avatars on repeated rows) still count.
                    let channelDiff = abs(Int(aRGB[ai * 3]) - Int(bRGB[bi * 3]))
                        + abs(Int(aRGB[ai * 3 + 1]) - Int(bRGB[bi * 3 + 1]))
                        + abs(Int(aRGB[ai * 3 + 2]) - Int(bRGB[bi * 3 + 2]))
                    let tone = min(48, channelDiff / 3)
                    let gradient = min(48, abs(aEdge - bEdge))
                    // Coarse/static passes read only the value;
                    // counting detail there was dead work in the
                    // hottest loop (~1400 shifts per pair).
                    if detail, edge > 16 {
                        detailCount += 1
                        // Per-pixel value (10*tone + 7*gradient)/10 < 6:
                        // this detail sample actually aligns.
                        if 10 * tone + 7 * gradient < 60 { matchedDetail += 1 }
                    }
                    total += Int64(10 * tone + 7 * gradient) * weight
                    weightSum += weight
                }
            }
        }}}}
        guard weightSum > 0, samples > 0 else { return nil }
        return MatchScore(value: Double(total) / (10.0 * Double(weightSum)),
                          detailRatio: Double(detailCount) / Double(samples),
                          bandHeight: hi - lo,
                          matchedDetailRatio: detailCount > 0
                              ? Double(matchedDetail) / Double(detailCount) : 0)
    }
}
