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

// MARK: - Liquid glass styling

extension Color {
    static let naiPink = Color(red: 1.0, green: 0.45, blue: 0.68)
    static let naiPurple = Color(red: 0.62, green: 0.45, blue: 0.98)
    static let naiDeep = Color(red: 0.16, green: 0.08, blue: 0.24)
}

struct GlassCard: ViewModifier {
    var radius: CGFloat = 28
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15), Color.naiPink.opacity(0.45)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2)
            )
            .shadow(color: Color.naiPurple.opacity(0.28), radius: 24, x: 0, y: 12)
            .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
    }
}

extension View {
    func glassCard(radius: CGFloat = 28) -> some View {
        modifier(GlassCard(radius: radius))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

struct LiquidBackground: View {
    @State private var drift = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.98, green: 0.90, blue: 0.96),
                                    Color(red: 0.90, green: 0.86, blue: 1.0),
                                    Color(red: 0.82, green: 0.90, blue: 1.0)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Color.naiPink.opacity(0.45))
                .frame(width: 340, height: 340)
                .blur(radius: 70)
                .offset(x: drift ? -110 : -140, y: drift ? -300 : -330)
            Circle()
                .fill(Color.naiPurple.opacity(0.42))
                .frame(width: 380, height: 380)
                .blur(radius: 80)
                .offset(x: drift ? 150 : 120, y: drift ? 320 : 290)
            Circle()
                .fill(Color(red: 0.55, green: 0.85, blue: 1.0).opacity(0.35))
                .frame(width: 260, height: 260)
                .blur(radius: 60)
                .offset(x: drift ? 90 : 60, y: drift ? -60 : -30)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
}

// MARK: - Main UI

struct ContentView: View {
    @State private var items: [PhotosPickerItem] = []
    @State private var result: UIImage?
    @State private var resultURL: URL?
    @State private var status = "按顺序选截图 每张滚动约半屏到三分之二屏 保留重叠行"
    @State private var busy = false
    @State private var appeared = false
    @State private var savedTick = 0

    var body: some View {
        ZStack {
            LiquidBackground()
            ScrollView {
                VStack(spacing: 18) {
                    header
                    previewCard
                    statusPill
                    pickerButton
                    if resultURL != nil {
                        actionRow
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    tipsCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 36)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
            }
            .scrollIndicators(.hidden)
            if busy {
                busyOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: busy)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: resultURL)
        .sensoryFeedback(.success, trigger: savedTick)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) {
                appeared = true
            }
        }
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
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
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

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56)
                    .shadow(color: Color.naiPink.opacity(0.5), radius: 14, x: 0, y: 6)
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("拼长图")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.naiDeep)
                Text("˚✧₊+ Nai +₊✧˚ · v5 液态玻璃")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.naiDeep.opacity(0.55))
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private var previewCard: some View {
        Group {
            if let r = result {
                Image(uiImage: r)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 560)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(10)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                        startPoint: .top, endPoint: .bottom))
                        .symbolEffect(.pulse, options: .repeating)
                    Text("选几张截图 拼成一张长图")
                        .font(.headline)
                        .foregroundStyle(Color.naiDeep.opacity(0.8))
                    Text("自动找重叠行对齐 原图 PNG 不压缩")
                        .font(.footnote)
                        .foregroundStyle(Color.naiDeep.opacity(0.5))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 54)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .glassCard()
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: result == nil)
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            Image(systemName: resultURL == nil ? "info.circle.fill" : "checkmark.seal.fill")
                .foregroundStyle(resultURL == nil ? Color.naiPurple : Color.naiPink)
            Text(status)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.naiDeep.opacity(0.75))
                .multilineTextAlignment(.leading)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassCard(radius: 20)
        .animation(.easeInOut(duration: 0.3), value: status)
    }

    private var pickerButton: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.title3.weight(.semibold))
                Text(result == nil ? "选择截图" : "重新选择截图")
                    .font(.title3.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.55), lineWidth: 1)
            )
            .shadow(color: Color.naiPink.opacity(0.45), radius: 18, x: 0, y: 8)
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }

    private var actionRow: some View {
        HStack(spacing: 14) {
            if let url = resultURL {
                Button {
                    saveToPhotos(url)
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down.fill")
                        .font(.headline)
                        .foregroundStyle(Color.naiDeep)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .glassCard(radius: 22)
                }
                .buttonStyle(PressableStyle())
                ShareLink(item: url) {
                    Label("分享 PNG", systemImage: "square.and.arrow.up.fill")
                        .font(.headline)
                        .foregroundStyle(Color.naiDeep)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .glassCard(radius: 22)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("怎么拼最稳", systemImage: "wand.and.stars")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.naiDeep.opacity(0.85))
            tipRow("1", "从上往下按顺序截图 每张滚动约半屏")
            tipRow("2", "相邻两张保留几行相同内容当重叠")
            tipRow("3", "一次最多选 20 张 同一台手机的截图")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassCard(radius: 24)
    }

    private func tipRow(_ n: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text(n)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                         startPoint: .top, endPoint: .bottom)))
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.naiDeep.opacity(0.65))
            Spacer(minLength: 0)
        }
    }

    private var busyOverlay: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(Color.naiPink)
            Text("正在拼接…")
                .font(.headline)
                .foregroundStyle(Color.naiDeep)
            Text("找重叠行对齐中")
                .font(.footnote)
                .foregroundStyle(Color.naiDeep.opacity(0.55))
        }
        .padding(.horizontal, 44)
        .padding(.vertical, 34)
        .glassCard(radius: 32)
        .shadow(color: Color.naiPurple.opacity(0.35), radius: 30, x: 0, y: 14)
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
                    if ok { savedTick += 1 }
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
