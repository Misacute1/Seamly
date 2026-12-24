import SwiftUI
import PhotosUI
import Photos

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
    @State private var status = "选多张有重叠的截图自动拼长图 无广告无水印"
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
            .navigationTitle("拼长图")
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
                    if let out = out {
                        let ui = UIImage(cgImage: out.image)
                        result = ui
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("StitchCap-\(Int(Date().timeIntervalSince1970)).png")
                        if let data = ui.pngData() {
                            try? data.write(to: url)
                            resultURL = url
                        }
                        let dysText = out.dys.map { String($0) }.joined(separator: ",")
                        status = "拼好了 \(out.image.width)x\(out.image.height) 位移 \(dysText)"
                    } else {
                        status = "拼接失败 换有重叠的截图再试"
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

struct StitchResult {
    let image: CGImage
    let dys: [Int]
}

// MARK: - Stitching

func stitch(_ imgs: [CGImage]) -> StitchResult? {
    guard let first = imgs.first else { return nil }
    let w = first.width
    var offsets = [0]
    var dys: [Int] = []
    for i in 1..<imgs.count {
        let dy = findDY(imgs[i - 1], imgs[i]) ?? Int(Double(imgs[i].height) * 0.6)
        dys.append(dy)
        offsets.append(offsets[i - 1] + dy)
    }
    let total = offsets[imgs.count - 1] + imgs[imgs.count - 1].height
    guard total > 0,
          let ctx = CGContext(data: nil, width: w, height: total,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.interpolationQuality = .none
    // First image complete (keeps the top bar).
    ctx.draw(first, in: CGRect(x: 0, y: total - first.height, width: w, height: first.height))
    // Later images: crop their top bar, draw the rest over the previous
    // image's bottom bar. The last image keeps its bottom bar.
    for i in 1..<imgs.count {
        let im = imgs[i]
        let h = im.height
        let topEx = Int(Double(h) * 0.14)
        let botEx = Int(Double(h) * 0.10)
        let crop = min(topEx, max(0, h - botEx - dys[i - 1]))
        guard crop < h,
              let part = im.cropping(to: CGRect(x: 0, y: crop, width: im.width, height: h - crop))
        else { continue }
        let y = total - offsets[i] - h
        ctx.draw(part, in: CGRect(x: 0, y: y, width: w, height: h - crop))
    }
    guard let out = ctx.makeImage() else { return nil }
    return StitchResult(image: out, dys: dys)
}

// MARK: - Pixel row template matching

/// RGB signature: for each row, `cols` evenly sampled pixels, flattened.
/// Row 0 is the top row of the image.
func signature(_ im: CGImage, cols: Int) -> [Float] {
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
            let x = cols > 1 ? c * (w - 1) / (cols - 1) : 0
            let p = rowBase + x * 4
            sig[sigBase + c * 3] = Float(px[p])
            sig[sigBase + c * 3 + 1] = Float(px[p + 1])
            sig[sigBase + c * 3 + 2] = Float(px[p + 2])
        }
    }
    return sig
}

/// Vertical box blur (radius 2) so the coarse search tolerates a 1-2px miss.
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

/// Per-row weight: rows with content (high variance) count more than
/// uniform background rows.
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

func findDY(_ a: CGImage, _ b: CGImage) -> Int? {
    let h = min(a.height, b.height)
    guard h > 200 else { return nil }
    let topEx = Int(Double(h) * 0.14)
    let botEx = Int(Double(h) * 0.10)

    func score(_ sa: [Float], _ sb: [Float], _ weights: [Float],
               _ stride: Int, _ dy: Int, _ rowStep: Int) -> Float {
        // b row y matches a row y + dy. Exclude b's top bar (y < topEx)
        // and a's bottom bar (y + dy > h - botEx).
        let y0 = topEx
        let y1 = h - botEx - dy
        let length = y1 - y0
        guard length >= 60 else { return 1e9 }
        var num: Float = 0
        var den: Float = 0
        var y = y0
        while y < y1 {
            let aBase = (y + dy) * stride
            let bBase = y * stride
            var d: Float = 0
            for k in 0..<stride { d += abs(sa[aBase + k] - sb[bBase + k]) }
            d /= Float(stride)
            let wgt = weights[y + dy]
            num += d * wgt
            den += wgt
            y += rowStep
        }
        // Penalise very short overlaps, which match too easily by chance.
        let penalty = Float(6.0 * max(0.0, 1.0 - Double(length) / (0.45 * Double(h))))
        return num / den + penalty
    }

    // Coarse search on blurred signatures.
    let coarseCols = 64
    let coarseStride = coarseCols * 3
    let saC = blurRows(signature(a, cols: coarseCols), height: a.height, stride: coarseStride)
    let sbC = blurRows(signature(b, cols: coarseCols), height: b.height, stride: coarseStride)
    guard !saC.isEmpty, !sbC.isEmpty else { return nil }
    let weightsC = rowWeights(saC, height: a.height, stride: coarseStride)
    var bestScore: Float = 1e9
    var bestDY = Int(Double(h) * 0.6)
    var dy = Int(Double(h) * 0.12)
    while dy <= Int(Double(h) * 0.92) {
        let s = score(saC, sbC, weightsC, coarseStride, dy, 3)
        if s < bestScore { bestScore = s; bestDY = dy }
        dy += 2
    }

    // Refine at full resolution within +-10px.
    let fineCols = 160
    let fineStride = fineCols * 3
    let saF = signature(a, cols: fineCols)
    let sbF = signature(b, cols: fineCols)
    guard !saF.isEmpty, !sbF.isEmpty else { return bestDY }
    let weightsF = rowWeights(saF, height: a.height, stride: fineStride)
    var fineScore: Float = 1e9
    var fineDY = bestDY
    for cand in max(1, bestDY - 10)...(bestDY + 10) {
        let s = score(saF, sbF, weightsF, fineStride, cand, 1)
        if s < fineScore { fineScore = s; fineDY = cand }
    }
    return fineScore < 20 ? fineDY : nil
}
