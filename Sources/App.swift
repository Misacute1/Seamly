import SwiftUI
import PhotosUI
import Photos
import Vision

@main
struct StitchApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var items: [PhotosPickerItem] = []
    @State private var result: UIImage?
    @State private var resultURL: URL?
    @State private var status = "按顺序选截图 每张滚动约半屏到三分之二屏 保留重叠行"
    @State private var busy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let r = result {
                    Image(uiImage: r)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 520)
                }
                Text(status)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
                    Text("选择截图").font(.title3)
                }
                if busy { ProgressView() }
                if let url = resultURL {
                    HStack(spacing: 28) {
                        Button("保存到相册") { saveToPhotos(url) }
                        ShareLink(item: url) { Text("分享 PNG") }
                    }
                }
            }
            .padding()
            .navigationTitle("拼长图 v4")
            .onChange(of: items) { _, v in
                guard !v.isEmpty else { return }
                busy = true
                status = "正在拼接"
                Task {
                    var imgs: [CGImage] = []
                    for item in v {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let ui = UIImage(data: data),
                           let cg = ui.cgImage {
                            imgs.append(cg)
                        }
                    }
                    let out = await Task.detached(priority: .userInitiated) {
                        stitch(imgs)
                    }.value
                    switch out {
                    case .success(let image, let dys, let methods):
                        let ui = UIImage(cgImage: image)
                        result = ui
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("StitchCap-\(Int(Date().timeIntervalSince1970)).png")
                        if let data = ui.pngData() {
                            try? data.write(to: url)
                            resultURL = url
                        }
                        let detail = zip(dys, methods).map { "\($0.0)(\($0.1))" }.joined(separator: ",")
                        status = "拼好了 \(image.width)x\(image.height) 位移 \(detail)"
                    case .failure(let message):
                        result = nil
                        resultURL = nil
                        status = message
                    }
                    busy = false
                }
            }
        }
    }

    func saveToPhotos(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async { status = "没有相册保存权限" }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }) { ok, _ in
                DispatchQueue.main.async {
                    status = ok ? "已保存到相册 原图 PNG" : "保存失败"
                }
            }
        }
    }
}

// MARK: - Constants (measured on real Shadowrocket screenshots)
// Translucent top bar (status + nav) ends near 12.2% of height.
// Floating bottom bar starts near 91.3% of height.
let topFrac = 0.13
let botFrac = 0.095
let minDYFrac = 0.03
let maxDYFrac = 0.76

enum StitchOutcome {
    case success(CGImage, [Int], [String])
    case failure(String)
}

func stitch(_ imgs: [CGImage]) -> StitchOutcome {
    guard imgs.count >= 2 else { return .failure("至少选 2 张截图") }
    let w = imgs[0].width
    let h = imgs[0].height
    for im in imgs where im.width != w || im.height != h {
        return .failure("截图尺寸不一致 请选同一台手机的截图")
    }
    let cache = SigCache()
    let ocrLines = imgs.map { recognizeLines($0) }
    var dys: [Int] = []
    var methods: [String] = []
    for i in 1..<imgs.count {
        guard let found = findDY(a: imgs[i - 1], b: imgs[i],
                                 ocrA: ocrLines[i - 1], ocrB: ocrLines[i],
                                 cache: cache, idxA: i - 1, idxB: i) else {
            return .failure("第 \(i + 1) 张和第 \(i) 张找不到可靠的共同内容 可能是重叠太少或顺序不对 请每张滚动约半屏保留重叠行后按顺序重选")
        }
        dys.append(found.dy)
        methods.append(found.method)
    }
    var offsets = [0]
    for dy in dys { offsets.append(offsets[offsets.count - 1] + dy) }
    let total = offsets[offsets.count - 1] + h
    // Seam in the middle of the overlapping content band of each pair.
    // Previous slice ends at the seam, next slice starts at seam-dy, so
    // neither the next image's top bar nor the previous floating bottom
    // bar is ever drawn. First image keeps its top, last keeps bottom.
    var seams: [Int] = []
    for dy in dys {
        let seam = Int(((Double(dy) + topFrac * Double(h) + Double(h) - botFrac * Double(h)) / 2).rounded())
        seams.append(seam)
    }
    guard let ctx = CGContext(data: nil, width: w, height: total,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return .failure("拼接失败 图片太大") }
    ctx.interpolationQuality = .none
    for i in 0..<imgs.count {
        let start = i == 0 ? 0 : seams[i - 1] - dys[i - 1]
        let end = i == imgs.count - 1 ? h : seams[i]
        guard end > start,
              let part = imgs[i].cropping(to: CGRect(x: 0, y: start, width: w, height: end - start))
        else { return .failure("拼接失败 切片异常") }
        let topY = offsets[i] + start
        ctx.draw(part, in: CGRect(x: 0, y: total - topY - (end - start),
                                  width: w, height: end - start))
    }
    guard let out = ctx.makeImage() else { return .failure("拼接失败") }
    return .success(out, dys, methods)
}

// MARK: - OCR text-line matching

struct OCRLine {
    let text: String
    let x: Double
    let y: Double
}

func recognizeLines(_ im: CGImage) -> [OCRLine] {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    req.usesLanguageCorrection = false
    req.minimumTextHeight = 0.006
    let handler = VNImageRequestHandler(cgImage: im, orientation: .up, options: [:])
    do { try handler.perform([req]) } catch { return [] }
    guard let obs = req.results else { return [] }
    var lines: [OCRLine] = []
    for o in obs {
        guard let cand = o.topCandidates(1).first, cand.confidence >= 0.3 else { continue }
        let text = normalize(cand.string)
        guard text.count >= 3 else { continue }
        let box = o.boundingBox
        let x = Double(box.origin.x + box.width / 2) * Double(im.width)
        let y = (1 - Double(box.origin.y + box.height / 2)) * Double(im.height)
        lines.append(OCRLine(text: text, x: x, y: y))
    }
    return lines
}

func normalize(_ s: String) -> String {
    var out = ""
    for scalar in s.lowercased().unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar) {
            out.unicodeScalars.append(scalar)
        }
    }
    return out
}

func fuzzyMatch(_ a: String, _ b: String) -> Bool {
    if a == b { return true }
    let aa = Array(a)
    let bb = Array(b)
    if aa.count < 7 || abs(aa.count - bb.count) > 1 { return false }
    if aa.count == bb.count {
        var diff: [Int] = []
        for i in 0..<aa.count where aa[i] != bb[i] { diff.append(i) }
        if diff.count != 1 { return false }
        let i = diff[0]
        // 入口1 vs 入口2 differ only in the last digit: different rows.
        if i == aa.count - 1 && aa[i].isNumber && bb[i].isNumber { return false }
        return true
    }
    let short = aa.count < bb.count ? aa : bb
    let long = aa.count < bb.count ? bb : aa
    var i = 0
    var j = 0
    var skips = 0
    while i < short.count && j < long.count {
        if short[i] == long[j] { i += 1; j += 1 }
        else { j += 1; skips += 1 }
        if skips > 1 { return false }
    }
    return true
}

enum OCRResult {
    case strong(Int)
    case weak(Int)
    case none
}

func ocrDY(_ linesA: [OCRLine], _ linesB: [OCRLine], width: Int, height: Int) -> OCRResult {
    let h = Double(height)
    func filt(_ lines: [OCRLine]) -> [OCRLine] {
        lines.filter { $0.y >= topFrac * h && $0.y <= (1 - botFrac) * h }
    }
    var a = filt(linesA)
    var b = filt(linesB)
    var countA: [String: Int] = [:]
    var countB: [String: Int] = [:]
    for l in a { countA[l.text, default: 0] += 1 }
    for l in b { countB[l.text, default: 0] += 1 }
    // Drop generic repeated lines (e.g. VLESS/WEBSOCKET/UDP on every row).
    a = a.filter { (countA[$0.text] ?? 0) <= 3 && (countB[$0.text] ?? 0) <= 3 }
    b = b.filter { (countA[$0.text] ?? 0) <= 3 && (countB[$0.text] ?? 0) <= 3 }
    var cands: [(dy: Double, text: String)] = []
    for la in a {
        for lb in b where abs(la.x - lb.x) <= 0.06 * Double(width) && fuzzyMatch(la.text, lb.text) {
            let dy = la.y - lb.y
            if dy >= minDYFrac * h && dy <= maxDYFrac * h {
                cands.append((dy, la.text))
            }
        }
    }
    if cands.isEmpty { return .none }
    cands.sort { $0.dy < $1.dy }
    var clusters: [[(dy: Double, text: String)]] = []
    for c in cands {
        if let last = clusters.last, let lastItem = last.last, c.dy - lastItem.dy <= 4 {
            clusters[clusters.count - 1].append(c)
        } else {
            clusters.append([c])
        }
    }
    func distinct(_ cluster: [(dy: Double, text: String)]) -> Int {
        Set(cluster.map { $0.text }).count
    }
    func median(_ cluster: [(dy: Double, text: String)]) -> Double {
        let sorted = cluster.map { $0.dy }.sorted()
        return sorted[sorted.count / 2]
    }
    clusters.sort {
        if distinct($0) != distinct($1) { return distinct($0) > distinct($1) }
        return $0.count > $1.count
    }
    let best = clusters[0]
    let bestDistinct = distinct(best)
    let med = median(best)
    if bestDistinct < 2 || best.count < 2 {
        return .weak(Int(med.rounded()))
    }
    for cluster in clusters.dropFirst() {
        if abs(median(cluster) - med) > 20 && distinct(cluster) >= bestDistinct {
            return .none
        }
    }
    return .strong(Int(med.rounded()))
}

// MARK: - Pixel matching (squared-difference score)

final class SigCache {
    var map: [String: [Float]] = [:]
    func signature(idx: Int, im: CGImage, cols: Int, blurred: Bool) -> [Float] {
        let key = "\(idx)-\(cols)-\(blurred)"
        if let hit = map[key] { return hit }
        var sig = makeSignature(im, cols: cols)
        if blurred { sig = blurRows(sig, height: im.height, stride: cols * 3) }
        map[key] = sig
        return sig
    }
}

func makeSignature(_ im: CGImage, cols: Int) -> [Float] {
    let w = im.width
    let h = im.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h,
                              bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return [] }
    ctx.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sig = [Float](repeating: 0, count: h * cols * 3)
    for y in 0..<h {
        let rowBase = y * w * 4
        let sigBase = y * cols * 3
        for c in 0..<cols {
            let frac = cols > 1 ? 0.02 + 0.935 * Double(c) / Double(cols - 1) : 0.5
            let x = Int(frac * Double(w - 1))
            let p = rowBase + x * 4
            sig[sigBase + c * 3] = Float(px[p])
            sig[sigBase + c * 3 + 1] = Float(px[p + 1])
            sig[sigBase + c * 3 + 2] = Float(px[p + 2])
        }
    }
    return sig
}

func blurRows(_ sig: [Float], height: Int, stride: Int) -> [Float] {
    var out = [Float](repeating: 0, count: sig.count)
    for y in 0..<height {
        let y0 = max(0, y - 2)
        let y1 = min(height - 1, y + 2)
        let n = Float(y1 - y0 + 1)
        for k in 0..<stride {
            var sum: Float = 0
            for yy in y0...y1 { sum += sig[yy * stride + k] }
            out[y * stride + k] = sum / n
        }
    }
    return out
}

func rowWeights(_ sig: [Float], height: Int, stride: Int) -> [Float] {
    var weights = [Float](repeating: 1, count: height)
    for y in 0..<height {
        let base = y * stride
        var mean: Float = 0
        for k in 0..<stride { mean += sig[base + k] }
        mean /= Float(stride)
        var variance: Float = 0
        for k in 0..<stride {
            let d = sig[base + k] - mean
            variance += d * d
        }
        let std = (variance / Float(stride)).squareRoot()
        weights[y] = 1 + min(std, 60) / 20
    }
    return weights
}

func pixelScore(_ sa: [Float], _ sb: [Float], _ weights: [Float],
                stride: Int, height: Int, dy: Int, rowStep: Int) -> Float {
    let top = Int(topFrac * Double(height))
    let bot = Int(botFrac * Double(height))
    let y0 = top
    let y1 = height - bot - dy
    if y1 - y0 < 40 { return 1e18 }
    var num: Float = 0
    var den: Float = 0
    var y = y0
    while y < y1 {
        let aBase = (y + dy) * stride
        let bBase = y * stride
        var d: Float = 0
        for k in 0..<stride {
            let diff = sa[aBase + k] - sb[bBase + k]
            d += diff * diff
        }
        d /= Float(stride)
        let wgt = weights[y + dy]
        num += d * wgt
        den += wgt
        y += rowStep
    }
    return num / den
}

struct PixelResult {
    let dy: Int?
    let weakDY: Int
    let best: Float
}

func pixelDY(a: CGImage, b: CGImage, cache: SigCache, idxA: Int, idxB: Int) -> PixelResult {
    let h = a.height
    let coarseCols = 64
    let coarseStride = coarseCols * 3
    let saC = cache.signature(idx: idxA, im: a, cols: coarseCols, blurred: true)
    let sbC = cache.signature(idx: idxB, im: b, cols: coarseCols, blurred: true)
    if saC.isEmpty || sbC.isEmpty { return PixelResult(dy: nil, weakDY: 0, best: 1e18) }
    let weightsC = rowWeights(saC, height: h, stride: coarseStride)
    var coarse: [(score: Float, dy: Int)] = []
    var dy = Int(minDYFrac * Double(h))
    while dy <= Int(maxDYFrac * Double(h)) {
        coarse.append((pixelScore(saC, sbC, weightsC, stride: coarseStride,
                                  height: h, dy: dy, rowStep: 3), dy))
        dy += 2
    }
    coarse.sort { $0.score < $1.score }
    var cands: [Int] = []
    for item in coarse {
        if cands.contains(where: { abs($0 - item.dy) < 24 }) { continue }
        cands.append(item.dy)
        if cands.count >= 5 { break }
    }
    let fineCols = 160
    let fineStride = fineCols * 3
    let saF = cache.signature(idx: idxA, im: a, cols: fineCols, blurred: false)
    let sbF = cache.signature(idx: idxB, im: b, cols: fineCols, blurred: false)
    if saF.isEmpty || sbF.isEmpty { return PixelResult(dy: nil, weakDY: cands.first ?? 0, best: 1e18) }
    let weightsF = rowWeights(saF, height: h, stride: fineStride)
    var fine: [(score: Float, dy: Int)] = []
    for cand in cands {
        var bestScore: Float = 1e18
        var bestDY = cand
        for d in (cand - 4)...(cand + 4) where d > 0 {
            let s = pixelScore(saF, sbF, weightsF, stride: fineStride,
                               height: h, dy: d, rowStep: 1)
            if s < bestScore { bestScore = s; bestDY = d }
        }
        fine.append((bestScore, bestDY))
    }
    fine.sort { $0.score < $1.score }
    guard let best = fine.first else { return PixelResult(dy: nil, weakDY: 0, best: 1e18) }
    let second = fine.count > 1 ? fine[1].score : Float(1e18)
    if best.score < 400 && second > 4 * max(best.score, 1) {
        return PixelResult(dy: best.dy, weakDY: best.dy, best: best.score)
    }
    return PixelResult(dy: nil, weakDY: best.dy, best: best.score)
}

func refineDY(a: CGImage, b: CGImage, dy: Int,
              cache: SigCache, idxA: Int, idxB: Int) -> Int {
    let h = a.height
    let cols = 160
    let stride = cols * 3
    let sa = cache.signature(idx: idxA, im: a, cols: cols, blurred: false)
    let sb = cache.signature(idx: idxB, im: b, cols: cols, blurred: false)
    if sa.isEmpty || sb.isEmpty { return dy }
    let weights = rowWeights(sa, height: h, stride: stride)
    var bestScore: Float = 1e18
    var bestDY = dy
    for d in (dy - 6)...(dy + 6) where d > 0 {
        let s = pixelScore(sa, sb, weights, stride: stride, height: h, dy: d, rowStep: 1)
        if s < bestScore { bestScore = s; bestDY = d }
    }
    return bestDY
}

// MARK: - Combined decision (mirrors the locally validated Python logic)

func findDY(a: CGImage, b: CGImage, ocrA: [OCRLine], ocrB: [OCRLine],
            cache: SigCache, idxA: Int, idxB: Int) -> (dy: Int, method: String)? {
    let ocr = ocrDY(ocrA, ocrB, width: a.width, height: a.height)
    let pixel = pixelDY(a: a, b: b, cache: cache, idxA: idxA, idxB: idxB)
    switch ocr {
    case .strong(let dy):
        if let pdy = pixel.dy, abs(pdy - dy) > 6 {
            return (pdy, "像素")
        }
        return (refineDY(a: a, b: b, dy: dy, cache: cache, idxA: idxA, idxB: idxB), "文字")
    case .weak(let dy):
        if let pdy = pixel.dy {
            return (pdy, "像素")
        }
        if abs(dy - pixel.weakDY) <= 6 && pixel.best < 400 {
            return (refineDY(a: a, b: b, dy: dy, cache: cache, idxA: idxA, idxB: idxB), "文字+像素")
        }
        return nil
    case .none:
        if let pdy = pixel.dy {
            return (pdy, "像素")
        }
        return nil
    }
}
