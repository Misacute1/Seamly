import SwiftUI
import PhotosUI
import Photos
import Vision
import ImageIO

@main
struct StitchApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

// MARK: - Design system (build20 Liquid Glass material tiers)
// Root cause of the grey "cement" look in build19: one GlassEffectContainer
// wrapped the whole scrolling page, so every card/button merged into a single
// frosted mass; large content cards and the controls nested inside them all
// used .regular glass (glass on glass) over a near-white background with no
// colour to refract, and #8A subtext sat on that grey.
// Tiers now separate content from the functional glass layer:
//   contentCard   large cards: .clear glass, white tint, edge highlight.
//                 Highly transparent so background colour/brightness show
//                 through; dark text stays legible on the light backdrop.
//   glassButton   standalone actions on the background: .regular interactive
//                 glass, blue tint only as an accent, never opaque blue.
//   insetControl  controls sitting ON a card: tinted fill + hairline, no
//                 second glass layer (Apple: never glass on glass).
//   floatingGlass nav/menu/search/busy surfaces floating over content:
//                 .regular glass with a light white tint for legibility.
// Type follows the iOS native scale: 34 / 22 / 17 / 15 / 13 / 11 / 10.

extension Color {
    static let ink = Color(red: 0.07, green: 0.07, blue: 0.08)          // #111
    static let softInk = Color(red: 0.10, green: 0.10, blue: 0.12)      // #1A1A1E
    static let subGray = Color(red: 0.40, green: 0.42, blue: 0.46)      // secondary, darkened for contrast on glass
    static let accentBlue = Color(red: 0.04, green: 0.52, blue: 1.0)    // #0A84FF
}

extension Font {
    // 浪漫雅圆 Serif, native type scale sizes, fixed so Dynamic Type
    // cannot drift them on device.
    static func yayuan(_ size: CGFloat) -> Font {
        .custom("YaYuanSerif-Medium", size: size)
    }
}

// Specular edge: bright at the top, fading down the sides, faint cool
// reflection at the bottom. Drawn above the material, below nothing else,
// and never intercepts touches.
struct GlassEdge: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.95),
                                            Color.white.opacity(0.35),
                                            Color(red: 0.62, green: 0.78, blue: 1.0).opacity(0.28)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }
}

struct ContentCard: ViewModifier {
    var radius: CGFloat = 24
    func body(content: Content) -> some View {
        content
            .glassEffect(.clear.tint(Color.white.opacity(0.30)),
                         in: .rect(cornerRadius: radius))
            .modifier(GlassEdge(radius: radius))
            .shadow(color: Color(red: 0.20, green: 0.35, blue: 0.60).opacity(0.08),
                    radius: 16, x: 0, y: 6)
    }
}

struct GlassButtonSurface: ViewModifier {
    var radius: CGFloat = 22
    var prominent = false
    func body(content: Content) -> some View {
        content
            .glassEffect(.regular.tint(prominent ? Color.accentBlue.opacity(0.20)
                                                  : Color.white.opacity(0.38)).interactive(),
                         in: .rect(cornerRadius: radius))
            .modifier(GlassEdge(radius: radius))
            .shadow(color: Color(red: 0.20, green: 0.35, blue: 0.60).opacity(0.10),
                    radius: 10, x: 0, y: 3)
    }
}

struct FloatingGlass: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .glassEffect(.regular.tint(Color.white.opacity(0.42)),
                         in: .rect(cornerRadius: radius))
            .modifier(GlassEdge(radius: radius))
            .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 6)
    }
}

// Controls on top of a card: translucent tinted fill and a hairline,
// deliberately not a second glass layer.
struct InsetControl: ViewModifier {
    var radius: CGFloat = 22
    var prominent = false
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(prominent ? Color.accentBlue.opacity(0.14)
                                    : Color.white.opacity(0.55))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.85), lineWidth: 0.8)
                    }
            }
    }
}

struct IconTile: ViewModifier {
    var blue: Bool
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(blue ? Color.accentBlue.opacity(0.12) : Color.white.opacity(0.60))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.90), lineWidth: 0.8)
                }
        }
    }
}

extension View {
    func contentCard(radius: CGFloat = 24) -> some View { modifier(ContentCard(radius: radius)) }
    func glassButton(radius: CGFloat = 22, prominent: Bool = false) -> some View {
        modifier(GlassButtonSurface(radius: radius, prominent: prominent))
    }
    func floatingGlass(radius: CGFloat = 22) -> some View { modifier(FloatingGlass(radius: radius)) }
    func insetControl(radius: CGFloat = 22, prominent: Bool = false) -> some View {
        modifier(InsetControl(radius: radius, prominent: prominent))
    }
    func riseIn(_ shown: Bool, delay: Double, reduceMotion: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: (shown || reduceMotion) ? 0 : 16)
            .animation(reduceMotion ? .easeOut(duration: 0.2)
                       : .spring(response: 0.45, dampingFraction: 0.88).delay(delay),
                       value: shown)
    }
}

// Liquid press: grows with elastic overshoot instead of shrinking
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(configuration.isPressed
                       ? .easeOut(duration: 0.12)
                       : .spring(response: 0.32, dampingFraction: 0.62),
                       value: configuration.isPressed)
    }
}

struct LiquidBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.93, green: 0.97, blue: 1.0),
                                    Color(red: 0.97, green: 0.99, blue: 1.0),
                                    Color(red: 0.94, green: 0.96, blue: 1.0)],
                           startPoint: .top, endPoint: .bottom)
            // Saturated-but-light colour fields. Clear glass needs colour
            // behind it to refract; on near-white it renders as grey.
            // Fields cross card edges so the lensing reads at the rim.
            blob(420, -150, -300, Color(red: 0.45, green: 0.72, blue: 1.0), 0.42)
            blob(360, 190, -120, Color(red: 0.45, green: 0.92, blue: 0.82), 0.34)
            blob(460, -190, 210, Color(red: 0.66, green: 0.72, blue: 1.0), 0.36)
            blob(380, 200, 430, Color(red: 0.50, green: 0.80, blue: 1.0), 0.38)
            blob(300, 60, 760, Color(red: 1.0, green: 0.82, blue: 0.70), 0.26)
        }
        .ignoresSafeArea()
    }
    private func blob(_ size: CGFloat, _ x: CGFloat, _ y: CGFloat, _ color: Color, _ a: Double) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(a), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .offset(x: x, y: y)
    }
}

// MARK: - History store (已拼)

struct HistoryItem: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int
    let width: Int
    let height: Int
    var id: String { url.path }
}

enum HistoryStore {
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stitched", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ data: Data, ext: String = "png") -> URL? {
        let url = dir.appendingPathComponent("StitchCap-\(Int(Date().timeIntervalSince1970)).\(ext)")
        do { try data.write(to: url); return url } catch { return nil }
    }
    static func load() -> [HistoryItem] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }.map { u in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            var w = 0, h = 0
            if let src = CGImageSourceCreateWithURL(u as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
                h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            }
            return HistoryItem(url: u, date: v?.contentModificationDate ?? .distantPast,
                               bytes: v?.fileSize ?? 0, width: w, height: h)
        }.sorted { $0.date > $1.date }
    }
    private static let thumbCache = NSCache<NSString, UIImage>()
    static func thumb(_ url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 520, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        thumbCache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - One-tap same-batch screenshots (PHPhotoLibrary)

@MainActor
final class BatchStore: ObservableObject {
    @Published var assets: [PHAsset] = []          // time ascending
    @Published var thumbs: [String: UIImage] = [:]
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var loaded = false

    var latestDate: Date? { assets.last?.creationDate }
    var rangeText: String {
        guard let first = assets.first?.creationDate, let last = assets.last?.creationDate else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hans"); f.dateFormat = "HH:mm"
        let day = Calendar.current.isDateInToday(last) ? "今天"
            : Calendar.current.isDateInYesterday(last) ? "昨天" : Self.dayText(last)
        return "\(day) \(f.string(from: first)) \(f.string(from: last)) 尺寸一致"
    }
    var latestText: String {
        guard let d = latestDate else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hans"); f.dateFormat = "HH:mm"
        if Calendar.current.isDateInToday(d) { return "今天 \(f.string(from: d))" }
        if Calendar.current.isDateInYesterday(d) { return "昨天 \(f.string(from: d))" }
        return "\(Self.dayText(d)) \(f.string(from: d))"
    }
    static func dayText(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hans"); f.dateFormat = "M月d日"
        return f.string(from: d)
    }

    func refresh(requestIfNeeded: Bool = true) {
        auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if auth == .notDetermined && requestIfNeeded {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
                Task { @MainActor in self?.refresh(requestIfNeeded: false) }
            }
            return
        }
        loaded = true
        guard auth == .authorized || auth == .limited else { assets = []; return }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0 AND mediaType == %d AND creationDate > %@",
                                     PHAssetMediaSubtype.photoScreenshot.rawValue,
                                     PHAssetMediaType.image.rawValue,
                                     Date().addingTimeInterval(-7 * 24 * 3600) as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 100
        let fetched = PHAsset.fetchAssets(with: opts)
        var all: [PHAsset] = []
        fetched.enumerateObjects { a, _, _ in all.append(a) }
        assets = Self.group(all)
        loadThumbs()
    }

    // Newest-first input. Find newest batch of >=2: adjacent gap <180s, same pixel size, cap 20.
    static func group(_ desc: [PHAsset]) -> [PHAsset] {
        var i = 0
        while i < desc.count {
            var batch = [desc[i]]
            var j = i + 1
            while j < desc.count, batch.count < 20,
                  let prev = batch.last?.creationDate, let cur = desc[j].creationDate,
                  prev.timeIntervalSince(cur) < 180,
                  desc[j].pixelWidth == desc[i].pixelWidth,
                  desc[j].pixelHeight == desc[i].pixelHeight {
                batch.append(desc[j]); j += 1
            }
            if batch.count >= 2 { return batch.reversed() }
            i += 1
        }
        return []
    }

    private func loadThumbs() {
        let mgr = PHImageManager.default()
        for asset in assets where thumbs[asset.localIdentifier] == nil {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.isNetworkAccessAllowed = true
            mgr.requestImage(for: asset, targetSize: CGSize(width: 150, height: 230),
                             contentMode: .aspectFill, options: o) { [weak self] img, _ in
                guard let img else { return }
                Task { @MainActor in self?.thumbs[asset.localIdentifier] = img }
            }
        }
    }

    func originalImages(progress: @escaping (Int, Int) -> Void) async -> [CGImage] {
        var out: [CGImage] = []
        for (idx, asset) in assets.enumerated() {
            progress(idx, assets.count)
            if let cg = await Self.original(asset) { out.append(cg) }
        }
        progress(assets.count, assets.count)
        return out
    }

    private static func original(_ asset: PHAsset) async -> CGImage? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            var resumed = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, _, _, _ in
                guard !resumed else { return }
                resumed = true
                if let data, let ui = UIImage(data: data) { cont.resume(returning: ui.cgImage) }
                else { cont.resume(returning: nil) }
            }
        }
    }
}

// MARK: - Bottom drawer tab bar (240x64 floating glass shell, fill selection pill)

struct DrawerTabBar: View {
    @Binding var tab: Int
    @State private var drag: CGFloat = 0
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var pillX: CGFloat {
        let base: CGFloat = tab == 0 ? -58 : 58
        // Rubber-band past the ends like liquid glass
        let raw = base + drag
        if raw < -58 { return -58 + (raw + 58) * 0.22 }
        if raw > 58 { return 58 + (raw - 58) * 0.22 }
        return raw
    }
    private var effectiveTab: Int { pillX > 0 ? 1 : 0 }
    private var pillScale: CGFloat { dragging && !reduceMotion ? 1.10 : 1.0 }
    @Namespace private var glassNamespace
    var body: some View {
        GlassEffectContainer(spacing: 8) {
        ZStack {
            Color.clear
                .frame(width: 240, height: 64)
                .glassEffect(.regular.tint(Color.white.opacity(0.38)), in: .capsule)
                .glassEffectID("drawer-shell", in: glassNamespace)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.95),
                                                Color.white.opacity(0.30)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.8)
                        .allowsHitTesting(false)
                }
            // Selected pill sits ON the glass shell, so it is a light
            // vibrant fill, not a second glass layer. Growth is capped
            // (1.10 / 1.06) so it never clips outside the shell.
            Capsule()
                .fill(Color.white.opacity(0.78))
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.95), lineWidth: 0.8)
                }
            .frame(width: 116, height: 56)
            .scaleEffect(x: pillScale, y: dragging && !reduceMotion ? 1.06 : 1.0)
            .shadow(color: Color.black.opacity(dragging ? 0.10 : 0.05), radius: dragging ? 12 : 6, x: 0, y: dragging ? 4 : 2)
            .offset(x: pillX, y: dragging && !reduceMotion ? -2 : 0)
            .animation(dragging ? .spring(response: 0.32, dampingFraction: 0.72) : (reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.68)), value: dragging)
            .animation(dragging ? nil : (reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.68)), value: pillX)
            HStack(spacing: 0) {
                tabLabel(0, "拼图", "rectangle.on.rectangle")
                tabLabel(1, "已拼", "photo")
            }
            .padding(4)
        }
        }
        .frame(width: 240, height: 64)
        .shadow(color: Color.black.opacity(0.08), radius: 16, x: 0, y: 5)
        .contentShape(Capsule())
        .simultaneousGesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !dragging {
                    // Press: jump pill under finger side for liquid feel
                    dragging = true
                }
                drag = v.translation.width
            }
            .onEnded { v in
                let target: Int
                if abs(v.translation.width) < 6 {
                    target = v.location.x > 120 ? 1 : 0
                } else {
                    target = pillX + v.predictedEndTranslation.width * 0.12 > 0 ? 1 : 0
                }
                dragging = false
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.68)) {
                    tab = target; drag = 0
                }
            })
    }
    private func setTab(_ i: Int) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.68)) { tab = i; drag = 0 }
    }
    private func tabLabel(_ i: Int, _ title: String, _ icon: String) -> some View {
        Button { setTab(i) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .light))
                Text(title).font(.yayuan(11))
            }
            .foregroundStyle(effectiveTab == i ? Color.accentBlue : Color.ink)
            .frame(width: 116, height: 56)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - 已拼 gallery

struct GalleryView: View {
    @Binding var items: [HistoryItem]
    @Binding var tab: Int
    var topCapsule: AnyView
    @State private var selected: HistoryItem?
    @State private var detailDrag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @Namespace private var ns

    private var filtered: [HistoryItem] {
        guard !query.isEmpty else { return items }
        return items.filter { Self.dateText($0.date).contains(query) }
    }
    private func closeDetail() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)) {
            selected = nil; detailDrag = 0
        }
    }
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hans"); f.dateFormat = "M月d日 HH:mm"
        return f
    }()
    static func dateText(_ d: Date) -> String { dateFormatter.string(from: d) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("已拼").font(.yayuan(34)).foregroundStyle(Color.ink)
                Spacer()
                topCapsule
            }
            .padding(.bottom, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Color.subGray)
                TextField("搜索长图", text: $query)
                    .font(.yayuan(15)).foregroundStyle(Color.ink)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .floatingGlass(radius: 22)
            .padding(.bottom, 16)
            HStack(alignment: .center) {
                Text("图库").font(.yayuan(22)).foregroundStyle(Color.ink)
                Spacer()
                Text("共 \(filtered.count) 张").font(.yayuan(13)).foregroundStyle(Color.accentBlue)
            }
            .padding(.bottom, 12)
            if filtered.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 34, weight: .light)).foregroundStyle(Color.subGray)
                    Text(items.isEmpty ? "还没有拼好的长图" : "没搜到长图")
                        .font(.yayuan(17)).foregroundStyle(Color.softInk)
                    Text("拼好会自动存到这里").font(.yayuan(13)).foregroundStyle(Color.subGray)
                    Button { tab = 0 } label: {
                        Text("去拼一张").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                            .frame(width: 180, height: 44).insetControl(radius: 22, prominent: true)
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.top, 6)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 44).contentCard()
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)], spacing: 20) {
                    ForEach(filtered) { item in
                        Button { withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { selected = item } } label: {
                            VStack(spacing: 0) {
                                Group {
                                    if let t = HistoryStore.thumb(item.url) {
                                        Image(uiImage: t).resizable().scaledToFill()
                                    } else { Color.white.opacity(0.5) }
                                }
                                .frame(minWidth: 0, maxWidth: .infinity)
                                .frame(height: 112)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color(red: 0.84, green: 0.84, blue: 0.86).opacity(0.4), lineWidth: 0.7))
                                .matchedGeometryEffect(id: item.id, in: ns)
                                Text(Self.dateText(item.date))
                                    .font(.yayuan(13)).foregroundStyle(Color.softInk)
                                    .multilineTextAlignment(.center)
                                    .padding(.top, 8)
                                Text(item.width > 0 ? "\(item.width) × \(item.height) \(item.url.pathExtension.uppercased())" : "\(item.url.pathExtension.uppercased())")
                                    .font(.yayuan(10)).foregroundStyle(Color.subGray)
                                    .multilineTextAlignment(.center)
                                    .padding(.top, 3)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        }
        .overlay {
            if let item = selected {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                        .onTapGesture { closeDetail() }
                    VStack(spacing: 14) {
                        if let t = HistoryStore.thumb(item.url) {
                            Image(uiImage: t).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 560)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .matchedGeometryEffect(id: item.id, in: ns)
                        }
                        HStack(spacing: 12) {
                            Button { closeDetail() } label: {
                                Text("关闭").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                                    .frame(maxWidth: .infinity, minHeight: 44).glassButton(radius: 22)
                            }.buttonStyle(PressableStyle())
                            ShareLink(item: item.url) {
                                Text("分享").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                                    .frame(maxWidth: .infinity, minHeight: 44).glassButton(radius: 22)
                            }.buttonStyle(PressableStyle())
                            Button(role: .destructive) {
                                try? FileManager.default.removeItem(at: item.url)
                                items = HistoryStore.load(); closeDetail()
                            } label: {
                                Image(systemName: "trash").font(.system(size: 16)).foregroundStyle(.red)
                                    .frame(width: 56, height: 44).glassButton(radius: 22)
                            }.buttonStyle(PressableStyle())
                        }
                    }
                    .padding(16)
                    .offset(y: detailDrag)
                    .gesture(DragGesture()
                        .onChanged { v in detailDrag = max(0, v.translation.height) }
                        .onEnded { v in
                            if v.translation.height > 90 { closeDetail() }
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { detailDrag = 0 }
                        })
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86), value: selected?.id)
    }
}

struct HistoryDetail: View {
    let item: HistoryItem
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var confirmDelete = false
    @State private var status = ""
    var body: some View {
        ZStack {
            LiquidBackground()
            VStack(spacing: 14) {
                HStack {
                    Text("长图").font(.yayuan(22)).foregroundStyle(Color.ink)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Color.subGray)
                    }.buttonStyle(PressableStyle())
                }
                if let img = UIImage(contentsOfFile: item.url.path) {
                    ScrollView([.vertical, .horizontal], showsIndicators: false) {
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(width: 330 * zoom)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .gesture(MagnificationGesture()
                        .onChanged { v in zoom = min(4, max(1, lastZoom * v)) }
                        .onEnded { _ in lastZoom = zoom })
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            zoom = zoom > 1 ? 1 : 2; lastZoom = zoom
                        }
                    }
                    Text("\(img.cgImage?.width ?? 0) × \(img.cgImage?.height ?? 0) \(max(1, item.bytes / 1024)) KB 双指缩放")
                        .font(.yayuan(13)).foregroundStyle(Color.subGray)
                }
                if !status.isEmpty {
                    Text(status).font(.yayuan(13)).foregroundStyle(Color.accentBlue)
                }
                HStack(spacing: 12) {
                    Button { save() } label: {
                        Text("保存到相册").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                            .frame(maxWidth: .infinity, minHeight: 44).glassButton(radius: 22)
                    }.buttonStyle(PressableStyle())
                    ShareLink(item: item.url) {
                        Text("分享").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                            .frame(maxWidth: .infinity, minHeight: 44).glassButton(radius: 22)
                    }.buttonStyle(PressableStyle())
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Image(systemName: "trash").font(.system(size: 16)).foregroundStyle(.red)
                            .frame(width: 56, height: 44).glassButton(radius: 22)
                    }.buttonStyle(PressableStyle())
                }
            }
            .padding(16)
        }
        .confirmationDialog("删除这张长图", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { onDelete() }
            Button("取消", role: .cancel) {}
        }
    }
    func save() {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async { status = "没有相册保存权限" }; return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: item.url)
            }) { ok, _ in DispatchQueue.main.async { status = ok ? "已保存到相册" : "保存失败" } }
        }
    }
}

struct PreviewSelection: Identifiable { let index: Int; var id: Int { index } }

struct BatchPreview: View {
    let assets: [PHAsset]
    @State private var index: Int
    @State private var images: [String: UIImage] = [:]
    @Environment(\.dismiss) private var dismiss
    init(assets: [PHAsset], start: Int) { self.assets = assets; _index = State(initialValue: start) }
    var body: some View {
        ZStack {
            LiquidBackground()
            TabView(selection: $index) {
                ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { i, asset in
                    Group {
                        if let img = images[asset.localIdentifier] {
                            Image(uiImage: img).resizable().scaledToFit()
                        } else {
                            ProgressView().tint(Color.accentBlue)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 64)
                    .tag(i)
                    .onAppear { load(asset) }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            VStack {
                HStack {
                    Text("\(index + 1) \(assets.count)").font(.yayuan(13)).foregroundStyle(Color.softInk)
                        .padding(.horizontal, 14).frame(height: 36).floatingGlass(radius: 18)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.ink).frame(width: 36, height: 36).floatingGlass(radius: 18)
                    }.buttonStyle(PressableStyle())
                }
                Spacer()
            }
            .padding(16)
        }
    }
    private func load(_ asset: PHAsset) {
        guard images[asset.localIdentifier] == nil else { return }
        let o = PHImageRequestOptions(); o.isNetworkAccessAllowed = true; o.deliveryMode = .highQualityFormat
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1179, height: 2556),
                                              contentMode: .aspectFit, options: o) { img, _ in
            if let img { DispatchQueue.main.async { images[asset.localIdentifier] = img } }
        }
    }
}

// MARK: - Main UI

struct ContentView: View {
    @State private var items: [PhotosPickerItem] = []
    @State private var result: UIImage?
    @State private var resultURL: URL?
    @State private var resultBytes = 0
    @State private var seamDetail = ""
    @State private var shotCount = 0
    @State private var status = ""
    @State private var busy = false
    @State private var busyStage = ""
    @State private var busyProgress: Double = 0
    @State private var appeared = false
    @State private var savedTick = 0
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var showDetail = false
    @State private var showTip = false
    @State private var tab = 0
    @State private var history: [HistoryItem] = []
    @StateObject private var batch = BatchStore()
    @AppStorage("autoAlign") private var autoAlign = true
    @AppStorage("outputFormat") private var outputFormat = "PNG"
    @State private var showMenu = false
    @State private var previewIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            LiquidBackground()
            ScrollView(showsIndicators: false) {
                Group {
                    if tab == 1 {
                        GalleryView(items: $history, tab: $tab, topCapsule: AnyView(topCapsule))
                            .transition(.opacity.combined(with: .offset(x: reduceMotion ? 0 : 14)))
                    } else {
                        stitchPage
                            .transition(.opacity.combined(with: .offset(x: reduceMotion ? 0 : -14)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 118)
            }
            VStack {
                Spacer()
                DrawerTabBar(tab: $tab)
                    .padding(.bottom, 20)
            }
            .ignoresSafeArea(edges: .bottom)
            if busy { busyOverlay.transition(.opacity) }
            if showMenu { glassMenu.transition(.opacity.combined(with: .offset(y: -6))) }
        }
        .dynamicTypeSize(.large)
        .animation(reduceMotion ? .easeOut(duration: 0.2)
                   : .spring(response: 0.38, dampingFraction: 0.86), value: tab)
        .animation(.easeOut(duration: 0.2), value: busy)
        .sensoryFeedback(.success, trigger: savedTick)
        .onAppear {
            appeared = true
            history = HistoryStore.load()
            batch.refresh()
        }
        .onChange(of: tab) { _, newTab in
            guard newTab == 1 else { return }
            Task.detached(priority: .utility) {
                let loaded = HistoryStore.load()
                await MainActor.run { history = loaded }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { batch.refresh(requestIfNeeded: false) }
        }
        .onChange(of: items) { _, v in
            guard !v.isEmpty else { return }
            Task { await runManual(v) }
        }
        .fullScreenCover(item: Binding(get: { previewIndex.map { PreviewSelection(index: $0) } },
                                       set: { previewIndex = $0?.index })) { sel in
            BatchPreview(assets: batch.assets, start: sel.index)
        }
        .alert("截图提示", isPresented: $showTip) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("请用同一台手机的截图 尺寸一致 按顺序截 每次滚动约半屏 保留几行重叠")
        }
    }

    // MARK: Top capsule 96x52, ··· + gap 22

    private var topCapsule: some View {
        HStack(spacing: 22) {
            Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) { showMenu.toggle() } } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.accentBlue)
                    .frame(width: 28, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Color.accentBlue)
                    .frame(width: 18, height: 52)
                    .contentShape(Rectangle())
            }
            .disabled(busy)
        }
        .padding(.horizontal, 14)
        .frame(width: 96, height: 52)
        .floatingGlass(radius: 26)
    }

    // MARK: Custom white glass menu (no system grey menu)

    private var glassMenu: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001).ignoresSafeArea()
                .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { showMenu = false } }
            VStack(alignment: .leading, spacing: 0) {
                Text("输出格式").font(.yayuan(11)).foregroundStyle(Color.subGray)
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
                ForEach(["PNG", "JPG"], id: \.self) { fmt in
                    Button {
                        outputFormat = fmt
                        withAnimation(.easeOut(duration: 0.18)) { showMenu = false }
                    } label: {
                        HStack {
                            Text(fmt).font(.yayuan(17)).foregroundStyle(Color.softInk)
                            Spacer()
                            if outputFormat == fmt {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.accentBlue)
                            }
                        }
                        .padding(.horizontal, 16).frame(height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
                Rectangle().fill(Color(red: 0.55, green: 0.62, blue: 0.72).opacity(0.22))
                    .frame(height: 0.7).padding(.horizontal, 16).padding(.vertical, 6)
                Button {
                    for item in history { try? FileManager.default.removeItem(at: item.url) }
                    history = HistoryStore.load()
                    withAnimation(.easeOut(duration: 0.18)) { showMenu = false }
                } label: {
                    Text("清空已拼历史").font(.yayuan(17)).foregroundStyle(.red)
                        .padding(.horizontal, 16).frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                Text("拼图 v10 1.8 build 20").font(.yayuan(11)).foregroundStyle(Color.subGray)
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 14)
            }
            .frame(width: 220)
            .floatingGlass(radius: 20)
            .padding(.trailing, 16).padding(.top, 72)
        }
    }

    // MARK: 拼图 page

    private var stitchPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("拼图").font(.yayuan(34)).foregroundStyle(Color.ink)
                Spacer()
                topCapsule
            }
            .padding(.bottom, 24)
            .riseIn(appeared, delay: 0, reduceMotion: reduceMotion)

            HStack(alignment: .center, spacing: 8) {
                Text("最近一批截图").font(.yayuan(22)).foregroundStyle(Color.ink)
                if !batch.assets.isEmpty {
                    Text("\(batch.latestText)").font(.yayuan(13)).foregroundStyle(Color.accentBlue)
                }
            }
            .padding(.bottom, 12)
            .riseIn(appeared, delay: 0.07, reduceMotion: reduceMotion)

            batchCard
                .padding(.bottom, 16)
                .riseIn(appeared, delay: 0.14, reduceMotion: reduceMotion)

            Text("开始拼图").font(.yayuan(22)).foregroundStyle(Color.ink)
                .padding(.bottom, 12)
                .riseIn(appeared, delay: 0.21, reduceMotion: reduceMotion)

            listCard
                .padding(.bottom, 12)
                .riseIn(appeared, delay: 0.28, reduceMotion: reduceMotion)

            manualButton
                .riseIn(appeared, delay: 0.35, reduceMotion: reduceMotion)

            if result != nil {
                resultCard.padding(.top, 16)
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 14)))
            }
            if !status.isEmpty {
                Text(status).font(.yayuan(13)).foregroundStyle(Color.accentBlue)
                    .padding(.top, 12)
            }

            Text("怎么拼最稳").font(.yayuan(22)).foregroundStyle(Color.ink)
                .padding(.top, 16).padding(.bottom, 12)
                .riseIn(appeared, delay: 0.42, reduceMotion: reduceMotion)
            tipsCard.riseIn(appeared, delay: 0.49, reduceMotion: reduceMotion)
        }
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !batch.assets.isEmpty {
                Text("同批截图 \(batch.assets.count) 张")
                    .font(.yayuan(17)).foregroundStyle(Color.softInk)
                Text(batch.rangeText).font(.yayuan(13)).foregroundStyle(Color.subGray)
                    .padding(.top, -8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(batch.assets.enumerated()), id: \.element.localIdentifier) { idx, asset in
                          Button { previewIndex = idx } label: {
                            Group {
                                if let t = batch.thumbs[asset.localIdentifier] {
                                    Image(uiImage: t).resizable().scaledToFill()
                                } else { Color.white.opacity(0.55) }
                            }
                            .frame(width: 64, height: 98)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(busy && Double(idx) < busyProgress * Double(batch.assets.count)
                                              ? Color.accentBlue : Color(red: 0.84, green: 0.84, blue: 0.86).opacity(0.5),
                                              lineWidth: busy ? 2 : 0.7))
                            .overlay(alignment: .topTrailing) {
                                if busy && Double(idx + 1) <= busyProgress * Double(batch.assets.count) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 16)).foregroundStyle(Color.accentBlue)
                                        .background(Circle().fill(.white))
                                        .offset(x: 4, y: -4)
                                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                                }
                            }
                            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: busyProgress)
                          }
                          .buttonStyle(PressableStyle())
                        }
                    }
                }
                if busy {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.black.opacity(0.08)).frame(height: 3)
                            Capsule().fill(Color.accentBlue)
                                .frame(width: geo.size.width * min(max(busyProgress, 0), 1), height: 3)
                            Rectangle().fill(LinearGradient(colors: [.clear, Color.accentBlue.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing))
                                .frame(width: 42, height: 3)
                                .offset(x: geo.size.width * min(max(busyProgress, 0), 1) - 21)
                        }
                    }
                    .frame(height: 3)
                    .animation(.easeOut(duration: 0.25), value: busyProgress)
                    .transition(.opacity)
                }
                Button { Task { await runBatch() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt").font(.system(size: 14, weight: .light))
                        Text("一键合成这批").font(.yayuan(15))
                    }
                    .foregroundStyle(Color.accentBlue)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .insetControl(radius: 22, prominent: true)
                }
                .buttonStyle(PressableStyle())
                .disabled(busy)
            } else {
                Text(batch.auth == .denied || batch.auth == .restricted
                     ? "授权相册后可一键选同批截图" : "暂无同批截图")
                    .font(.yayuan(17)).foregroundStyle(Color.softInk)
                Text(batch.auth == .denied || batch.auth == .restricted
                     ? "也可以用下面手动选择截图" : "截几张再回来 或用下面手动选择")
                    .font(.yayuan(13)).foregroundStyle(Color.subGray)
                    .padding(.top, -8)
                if batch.auth == .denied || batch.auth == .restricted {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("去设置授权").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                            .frame(maxWidth: .infinity, minHeight: 44).insetControl(radius: 22, prominent: true)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentCard()
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            row(icon: "photo", iconBlue: true, title: "选择截图",
                sub: "从相册按顺序选 最多 20 张") {
                PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
                    Text("选择").font(.yayuan(13)).foregroundStyle(Color.accentBlue)
                        .padding(.horizontal, 16).frame(height: 32).insetControl(radius: 16, prominent: true)
                        .frame(minHeight: 44).contentShape(Capsule())
                }
                .disabled(busy)
            }
            divider
            row(icon: "rectangle.on.rectangle", iconBlue: false, title: "自动找重叠行",
                sub: "相邻两张保留几行相同内容") {
                Toggle("", isOn: $autoAlign)
                    .labelsHidden()
                    .tint(Color.accentBlue)
                    .accessibilityLabel("自动找重叠行")
            }
            divider
            row(icon: "iphone", iconBlue: false, title: "同一台手机的截图",
                sub: "尺寸一致 原图 PNG") {
                Button { showTip = true } label: {
                    Text("提示").font(.yayuan(13)).foregroundStyle(Color.accentBlue)
                        .padding(.horizontal, 16).frame(height: 32).insetControl(radius: 16, prominent: true)
                        .frame(minHeight: 44).contentShape(Capsule())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.horizontal, 16)
        .contentCard()
    }

    private var divider: some View {
        Rectangle().fill(Color(red: 0.55, green: 0.62, blue: 0.72).opacity(0.22))
            .frame(height: 0.7).padding(.leading, 48)
    }

    private func row<Trailing: View>(icon: String, iconBlue: Bool, title: String, sub: String,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(iconBlue ? Color.accentBlue : Color.ink)
                .frame(width: 36, height: 36)
                .modifier(IconTile(blue: iconBlue))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.yayuan(17)).foregroundStyle(Color.softInk)
                Text(sub).font(.yayuan(13)).foregroundStyle(Color.subGray)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 52)
        .padding(.vertical, 4)
    }

    private var manualButton: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
            HStack(spacing: 8) {
                Image(systemName: "photo").font(.system(size: 15, weight: .light))
                Text("手动选择截图").font(.yayuan(15))
            }
            .foregroundStyle(Color.accentBlue)
            .frame(maxWidth: .infinity, minHeight: 44)
            .glassButton(radius: 22, prominent: true)
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }

    private var resultCard: some View {
        VStack(spacing: 12) {
            if let r = result {
                ScrollView([.vertical, .horizontal], showsIndicators: false) {
                    Image(uiImage: r).resizable().scaledToFit()
                        .frame(width: 320 * zoom)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .frame(maxHeight: 480)
                .gesture(MagnificationGesture()
                    .onChanged { v in zoom = min(4, max(1, lastZoom * v)) }
                    .onEnded { _ in lastZoom = zoom })
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        zoom = zoom > 1 ? 1 : 2; lastZoom = zoom
                    }
                }
                HStack(spacing: 8) {
                    if let cg = r.cgImage {
                        Text("\(cg.width) × \(cg.height) \(shotCount) 张 \(byteText)")
                            .font(.yayuan(13)).foregroundStyle(Color.subGray)
                    }
                    Spacer()
                    Button { showDetail.toggle() } label: {
                        Text(showDetail ? "收起" : "接缝").font(.yayuan(13))
                            .foregroundStyle(Color.accentBlue)
                    }
                    .buttonStyle(PressableStyle())
                }
                if showDetail && !seamDetail.isEmpty {
                    Text("接缝位移 \(seamDetail)").font(.yayuan(13))
                        .foregroundStyle(Color.subGray)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let url = resultURL {
                    HStack(spacing: 12) {
                        Button { saveToPhotos(url) } label: {
                            Text("保存到相册").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                                .frame(maxWidth: .infinity, minHeight: 44).insetControl(radius: 22, prominent: true)
                        }.buttonStyle(PressableStyle())
                        ShareLink(item: url) {
                            Text("分享 \(outputFormat)").font(.yayuan(15)).foregroundStyle(Color.accentBlue)
                                .frame(maxWidth: .infinity, minHeight: 44).insetControl(radius: 22)
                        }.buttonStyle(PressableStyle())
                    }
                }
            }
        }
        .padding(16)
        .contentCard()
    }

    private var byteText: String {
        resultBytes >= 1_048_576
            ? String(format: "%.1f MB", Double(resultBytes) / 1_048_576)
            : "\(max(1, resultBytes / 1024)) KB"
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            tipRow("1", "按顺序截图 每次滚动约半屏 保留几行重叠")
            tipRow("2", "同批截图点一键合成 不用逐张选")
            tipRow("3", "合成后保存原图 PNG 不压缩 无水印")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .contentCard()
    }

    private func tipRow(_ n: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text(n).font(.yayuan(10)).foregroundStyle(Color.accentBlue)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color(red: 0.89, green: 0.94, blue: 1.0).opacity(0.75)))
            Text(text).font(.yayuan(13)).foregroundStyle(Color.softInk)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 16)
    }

    private var busyOverlay: some View {
        VStack(spacing: 12) {
            if busyProgress >= 1 {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 42)).foregroundStyle(Color.accentBlue)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                ProgressView().controlSize(.large).tint(Color.accentBlue)
            }
            Text("正在拼接").font(.yayuan(17)).foregroundStyle(Color.softInk)
            Text(busyStage).font(.yayuan(13)).foregroundStyle(Color.subGray)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.08)).frame(height: 3)
                    Capsule().fill(Color.accentBlue)
                        .frame(width: geo.size.width * min(max(busyProgress, 0), 1), height: 3)
                }
            }
            .frame(width: 180, height: 3)
            .animation(.easeOut(duration: 0.25), value: busyProgress)
        }
        .padding(.horizontal, 44).padding(.vertical, 32)
        .floatingGlass(radius: 24)
    }

    // MARK: Pipeline

    private func runManual(_ v: [PhotosPickerItem]) async {
        busy = true; busyProgress = 0; status = ""
        var imgs: [CGImage] = []
        for (i, item) in v.enumerated() {
            busyStage = "读取截图 \(i + 1) \(v.count)"
            busyProgress = Double(i) / Double(max(v.count, 1)) * 0.5
            if let data = try? await item.loadTransferable(type: Data.self),
               let ui = UIImage(data: data), let cg = ui.cgImage {
                imgs.append(cg)
            }
        }
        await finish(imgs)
        items = []
    }

    private func runBatch() async {
        guard batch.assets.count >= 2 else { return }
        busy = true; busyProgress = 0; status = ""
        busyStage = "读取同批截图"
        let imgs = await batch.originalImages { done, total in
            Task { @MainActor in
                busyStage = "读取同批截图 \(done) \(total)"
                busyProgress = Double(done) / Double(max(total, 1)) * 0.5
            }
        }
        await finish(imgs)
    }

    private func finish(_ imgs: [CGImage]) async {
        busyStage = autoAlign ? "找重叠行对齐中" : "直接拼接中"
        busyProgress = 0.65
        let align = autoAlign
        let out = await Task.detached(priority: .userInitiated) {
            stitch(imgs, autoAlign: align)
        }.value
        busyProgress = 1
        withAnimation(reduceMotion ? .easeOut(duration: 0.2)
                      : .spring(response: 0.45, dampingFraction: 0.88)) {
            switch out {
            case .success(let image, let dys, let methods):
                let ui = UIImage(cgImage: image)
                result = ui
                shotCount = imgs.count
                zoom = 1; lastZoom = 1
                let isJPG = outputFormat == "JPG"
                if let data = isJPG ? ui.jpegData(compressionQuality: 0.95) : ui.pngData(),
                   let url = HistoryStore.save(data, ext: isJPG ? "jpg" : "png") {
                    resultURL = url
                    resultBytes = data.count
                    history = HistoryStore.load()
                }
                seamDetail = zip(dys, methods).map { "\($0.0)(\($0.1))" }.joined(separator: "  ")
                status = outputFormat == "JPG" ? "拼好了 JPG 高质量" : "拼好了 原图 PNG 不压缩"
                savedTick += 1
            case .failure(let message):
                result = nil
                resultURL = nil
                status = message
            }
            busy = false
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
                    status = ok ? "已保存到相册" : "保存失败"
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

func stitch(_ imgs: [CGImage], autoAlign: Bool = true) -> StitchOutcome {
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
        if !autoAlign {
            dys.append(h / 2)
            methods.append("直接")
            continue
        }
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
            return (refineDY(a: a, b: b, dy: dy, cache: cache, idxA: idxA, idxB: idxB), "文字 像素")
        }
        return nil
    case .none:
        if let pdy = pixel.dy {
            return (pdy, "像素")
        }
        return nil
    }
}
