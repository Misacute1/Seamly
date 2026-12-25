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

// MARK: - Design system (v8 clear glass, no grey material)

extension Color {
    static let naiPink = Color(red: 1.0, green: 0.42, blue: 0.66)
    static let naiRose = Color(red: 1.0, green: 0.62, blue: 0.78)
    static let naiPurple = Color(red: 0.58, green: 0.42, blue: 0.98)
    static let naiViolet = Color(red: 0.42, green: 0.30, blue: 0.88)
    static let naiDeep = Color(red: 0.15, green: 0.07, blue: 0.23)
    static let naiInk = Color(red: 0.24, green: 0.13, blue: 0.34)
}

extension Font {
    // Embedded subset of 浪漫雅圆 Serif (UI glyphs only, ~100KB)
    static func yayuan(_ size: CGFloat) -> Font {
        .custom("YaYuanSerif-Medium", size: size).weight(.heavy)
    }
}

struct GlassCard: ViewModifier {
    var radius: CGFloat = 30
    var tint: Double = 0.0
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    // v8: NO Material (it renders grey over pink).
                    // Clear glass = translucent white wash only, background orbs shine through.
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.46), .white.opacity(0.20),
                                     Color.naiRose.opacity(0.07 + tint)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    // diagonal sheen
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.34), .white.opacity(0.0), .white.opacity(0.10)],
                            startPoint: .top, endPoint: .bottom))
                    // bright specular rim
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(LinearGradient(
                            colors: [.white, .white.opacity(0.55),
                                     Color.naiPink.opacity(0.38),
                                     Color(red: 0.45, green: 0.85, blue: 1.0).opacity(0.38)],
                            startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.3)
                }
            }
            .shadow(color: Color.naiPink.opacity(0.16), radius: 20, x: 0, y: 10)
            .shadow(color: .white.opacity(0.35), radius: 3, x: 0, y: -1)
    }
}

extension View {
    func glassCard(radius: CGFloat = 30, tint: Double = 0.0) -> some View {
        modifier(GlassCard(radius: radius, tint: tint))
    }
    func riseIn(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 26)
            .scaleEffect(shown ? 1 : 0.97)
            .animation(.spring(response: 0.65, dampingFraction: 0.82).delay(delay), value: shown)
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1.0)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .shadow(color: Color.naiPink.opacity(configuration.isPressed ? 0.18 : 0.38),
                    radius: configuration.isPressed ? 6 : 16, x: 0, y: configuration.isPressed ? 2 : 8)
            .animation(.spring(response: 0.30, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

struct LiquidBackground: View {
    @State private var drift = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.99, green: 0.91, blue: 0.96),
                                    Color(red: 0.93, green: 0.87, blue: 1.0),
                                    Color(red: 0.83, green: 0.89, blue: 1.0)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            orb(Color.naiPink.opacity(0.72), 380, drift ? -120 : -150, drift ? -310 : -345, 72)
            orb(Color.naiPurple.opacity(0.66), 420, drift ? 160 : 128, drift ? 330 : 298, 84)
            orb(Color(red: 0.52, green: 0.84, blue: 1.0).opacity(0.55), 290,
                drift ? 96 : 62, drift ? -52 : -22, 62)
            orb(Color(red: 1.0, green: 0.78, blue: 0.62).opacity(0.44), 220,
                drift ? -150 : -178, drift ? 210 : 180, 56)
            // fine sparkle dust
            Canvas { ctx, size in
                var seed: UInt64 = 88172645463325252
                func rnd() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Double(seed >> 33) / Double(1 << 31)
                }
                for _ in 0..<70 {
                    let x = rnd() * size.width
                    let y = rnd() * size.height
                    let r = 0.7 + rnd() * 1.5
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                             with: .color(.white.opacity(0.25 + rnd() * 0.45)))
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
    private func orb(_ color: Color, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat, _ blur: CGFloat) -> some View {
        Circle().fill(color).frame(width: size, height: size).blur(radius: blur).offset(x: x, y: y)
    }
}


// MARK: - History store (已拼)
struct HistoryItem: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int
    var id: String { url.path }
}
enum HistoryStore {
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stitched", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ data: Data) -> URL? {
        let url = dir.appendingPathComponent("StitchCap-\(Int(Date().timeIntervalSince1970)).png")
        do { try data.write(to: url); return url } catch { return nil }
    }
    static func load() -> [HistoryItem] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "png" }.map { u in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return HistoryItem(url: u, date: v?.contentModificationDate ?? .distantPast, bytes: v?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }
    static func thumb(_ url: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 600, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
import ImageIO

// MARK: - Liquid glass drawer tab bar
struct DrawerTabBar: View {
    @Binding var tab: Int
    @GestureState private var dragX: CGFloat = 0
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let seg = w / 2
            let base = CGFloat(tab) * seg
            let x = min(max(base + dragX, 0), seg)
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.40), .white.opacity(0.16)],
                                              startPoint: .top, endPoint: .bottom))
                Capsule().strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.95), Color.naiPink.opacity(0.45),
                             Color(red:0.45,green:0.85,blue:1).opacity(0.45), .white.opacity(0.2)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                // selected magnifying refraction capsule, follows finger
                Capsule()
                    .fill(LinearGradient(
                        colors: [.white.opacity(0.62), Color.naiRose.opacity(0.20), .white.opacity(0.30)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Capsule().strokeBorder(LinearGradient(
                        colors: [.white, Color.naiPink.opacity(0.7),
                                 Color(red:0.4,green:0.85,blue:1).opacity(0.7), .white.opacity(0.6)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4))
                    .shadow(color: Color.naiPink.opacity(0.35), radius: 14, x: 0, y: 5)
                    .frame(width: seg - 8, height: 58)
                    .scaleEffect(dragX == 0 ? 1.0 : 1.10)
                    .offset(x: x + 4)
                HStack(spacing: 0) {
                    tabLabel(0, "拼图", "rectangle.stack.fill", seg)
                    tabLabel(1, "已拼", "photo.stack.fill", seg)
                }
            }
            .frame(height: 66)
            .shadow(color: Color.naiPink.opacity(0.22), radius: 22, x: 0, y: 10)
            .gesture(DragGesture(minimumDistance: 4)
                .updating($dragX) { v, state, _ in state = v.translation.width }
                .onEnded { v in
                    let target = base + v.translation.width + v.predictedEndTranslation.width * 0.25
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                        tab = target > seg / 2 ? 1 : 0
                    }
                })
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: tab)
            .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.85), value: dragX)
        }
        .frame(height: 66)
    }
    private func tabLabel(_ i: Int, _ title: String, _ icon: String, _ seg: CGFloat) -> some View {
        Button {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { tab = i }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 21, weight: .bold))
                Text(title).font(.yayuan(13))
            }
            .foregroundStyle(tab == i ? Color.naiViolet : Color.naiInk.opacity(0.55))
            .scaleEffect(tab == i ? 1.08 : 1.0)
            .frame(width: seg, height: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 已拼 gallery (iOS Photos style)
struct GalleryView: View {
    @Binding var items: [HistoryItem]
    @State private var selected: HistoryItem?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已拼").font(.yayuan(34)).foregroundStyle(Color.naiDeep)
                    Text("\(items.count) 张长图").font(.yayuan(14)).foregroundStyle(Color.naiInk.opacity(0.55))
                }
                Spacer()
            }
            if items.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 42, weight: .medium))
                        .foregroundStyle(LinearGradient(colors: [Color.naiPink, Color.naiPurple], startPoint: .top, endPoint: .bottom))
                    Text("还没有拼好的长图").font(.yayuan(19)).foregroundStyle(Color.naiDeep.opacity(0.85))
                    Text("去拼图栏选截图 拼好会自动存到这里").font(.yayuan(13.5)).foregroundStyle(Color.naiInk.opacity(0.5))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 70).glassCard()
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(items) { item in
                        Button { selected = item } label: {
                            Group {
                                if let t = HistoryStore.thumb(item.url) {
                                    Image(uiImage: t).resizable().scaledToFill()
                                } else {
                                    Color.naiRose.opacity(0.3)
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fit)
                            .clipped()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .sheet(item: $selected) { item in
            HistoryDetail(item: item) {
                try? FileManager.default.removeItem(at: item.url)
                items = HistoryStore.load()
                selected = nil
            }
        }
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
                    Text("长图").font(.yayuan(24)).foregroundStyle(Color.naiDeep)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Color.naiInk.opacity(0.5))
                    }.buttonStyle(.plain)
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
                    Text("\(img.cgImage?.width ?? 0) × \(img.cgImage?.height ?? 0) · \(max(1, item.bytes / 1024)) KB · 双指缩放")
                        .font(.yayuan(13)).foregroundStyle(Color.naiInk.opacity(0.55))
                }
                if !status.isEmpty {
                    Text(status).font(.yayuan(13.5)).foregroundStyle(Color.naiViolet)
                }
                HStack(spacing: 12) {
                    Button { save() } label: {
                        Label("保存到相册", systemImage: "square.and.arrow.down.fill")
                            .font(.yayuan(16)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                            .background(LinearGradient(colors: [Color.naiPink, Color.naiPurple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }.buttonStyle(PressableStyle())
                    ShareLink(item: item.url) {
                        Label("分享", systemImage: "square.and.arrow.up.fill")
                            .font(.yayuan(16)).foregroundStyle(Color.naiDeep)
                            .frame(maxWidth: .infinity).padding(.vertical, 16).glassCard(radius: 22, tint: 0.08)
                    }.buttonStyle(PressableStyle())
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Image(systemName: "trash.fill").font(.title3)
                            .foregroundStyle(.red)
                            .frame(width: 56).padding(.vertical, 16).glassCard(radius: 22)
                    }.buttonStyle(PressableStyle())
                }
            }
            .padding(20)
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

// MARK: - Main UI

struct ContentView: View {
    @State private var items: [PhotosPickerItem] = []
    @State private var result: UIImage?
    @State private var resultURL: URL?
    @State private var resultBytes = 0
    @State private var seamDetail = ""
    @State private var shotCount = 0
    @State private var status = "按顺序选截图 每张滚动约半屏到三分之二屏 保留重叠行"
    @State private var busy = false
    @State private var busyStage = ""
    @State private var appeared = false
    @State private var savedTick = 0
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var showDetail = false
    @State private var tab = 0
    @State private var history: [HistoryItem] = []

    var body: some View {
        ZStack {
            LiquidBackground()
            ScrollView {
                if tab == 1 {
                    GalleryView(items: $history)
                        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 120)
                        .transition(.opacity)
                } else {
                VStack(spacing: 16) {
                    header.riseIn(appeared, delay: 0.00)
                    previewCard.riseIn(appeared, delay: 0.07)
                    if result != nil { metaChips.riseIn(appeared, delay: 0.10) }
                    statusPill.riseIn(appeared, delay: 0.14)
                    pickerButton.riseIn(appeared, delay: 0.20)
                    if resultURL != nil {
                        actionRow.transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    tipsCard.riseIn(appeared, delay: 0.27)
                    footer.riseIn(appeared, delay: 0.33)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 120)
                }
            }
            VStack {
                Spacer()
                DrawerTabBar(tab: $tab)
                    .padding(.horizontal, 54)
                    .padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)
            if busy {
                busyOverlay.transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.82), value: busy)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: resultURL)
        .sensoryFeedback(.success, trigger: savedTick)
        .onAppear { appeared = true; history = HistoryStore.load() }
        .onChange(of: tab) { _, _ in history = HistoryStore.load() }
        .onChange(of: items) { _, v in
            guard !v.isEmpty else { return }
            busy = true
            busyStage = "读取截图 0/\(v.count)"
            status = "正在拼接"
            Task {
                var imgs: [CGImage] = []
                for (i, item) in v.enumerated() {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let ui = UIImage(data: data),
                       let cg = ui.cgImage {
                        imgs.append(cg)
                    }
                    busyStage = "读取截图 \(i + 1)/\(v.count)"
                }
                busyStage = "找重叠行对齐中"
                let out = await Task.detached(priority: .userInitiated) {
                    stitch(imgs)
                }.value
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                    switch out {
                    case .success(let image, let dys, let methods):
                        let ui = UIImage(cgImage: image)
                        result = ui
                        shotCount = imgs.count
                        zoom = 1; lastZoom = 1
                        if let data = ui.pngData(), let url = HistoryStore.save(data) {
                            resultURL = url
                            resultBytes = data.count
                            history = HistoryStore.load()
                        }
                        seamDetail = zip(dys, methods)
                            .map { "\($0.0)(\($0.1))" }.joined(separator: "  ")
                        status = "拼好了 原图 PNG 不压缩"
                        savedTick += 1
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

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(LinearGradient(colors: [Color.naiPink, Color.naiPurple, Color.naiViolet],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 58, height: 58)
                    .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(.white.opacity(0.65), lineWidth: 1))
                    .shadow(color: Color.naiPink.opacity(0.55), radius: 16, x: 0, y: 7)
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .white.opacity(0.6), radius: 4)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("拼长图")
                    .font(.yayuan(33))
                    .foregroundStyle(LinearGradient(colors: [Color.naiDeep, Color.naiViolet],
                                                    startPoint: .leading, endPoint: .trailing))
                Text("˚✧₊+ Nai +₊✧˚ · v8 清透液态玻璃")
                    .font(.yayuan(13.5))
                    .foregroundStyle(Color.naiInk.opacity(0.55))
            }
            Spacer()
            Text("PNG\n原图")
                .font(.yayuan(11.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.naiViolet)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassCard(radius: 16, tint: 0.06)
        }
        .padding(.horizontal, 2)
    }

    // MARK: Preview / empty state

    private var previewCard: some View {
        Group {
            if let r = result {
                VStack(spacing: 0) {
                    ScrollView([.vertical, .horizontal], showsIndicators: false) {
                        Image(uiImage: r)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 320 * zoom)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .frame(maxHeight: 540)
                    .gesture(MagnificationGesture()
                        .onChanged { v in zoom = min(4, max(1, lastZoom * v)) }
                        .onEnded { _ in lastZoom = zoom })
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            zoom = zoom > 1 ? 1 : 2
                            lastZoom = zoom
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "hand.pinch.fill").font(.caption2)
                        Text("双指缩放 双击放大 检查接缝")
                            .font(.yayuan(12.5))
                        Spacer()
                        Text("\(Int(zoom * 100))%")
                            .font(.yayuan(12.5))
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(Color.naiInk.opacity(0.5))
                    .padding(.top, 10)
                }
                .padding(12)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else {
                VStack(spacing: 16) {
                    emptyArt
                    Text("选几张截图 拼成一张长图")
                        .font(.yayuan(20))
                        .foregroundStyle(Color.naiDeep.opacity(0.88))
                    Text("自动找重叠行对齐 · 原图 PNG 不压缩 · 无水印")
                        .font(.yayuan(13.5))
                        .foregroundStyle(Color.naiInk.opacity(0.52))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .glassCard()
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: result == nil)
    }

    private var emptyArt: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(
                        colors: [.white.opacity(0.50), Color.naiRose.opacity(0.22)],
                        startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.9), lineWidth: 1))
                    .frame(width: 74, height: 104)
                    .rotationEffect(.degrees(Double(i - 1) * 11))
                    .offset(x: CGFloat(i - 1) * 34, y: CGFloat(abs(i - 1)) * 7)
                    .shadow(color: Color.naiPurple.opacity(0.25), radius: 12, x: 0, y: 6)
            }
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                startPoint: .top, endPoint: .bottom))
                .symbolEffect(.pulse, options: .repeating)
        }
        .frame(height: 124)
    }

    // MARK: Result meta

    private var metaChips: some View {
        HStack(spacing: 9) {
            if let r = result, let cg = r.cgImage {
                chip("aspectratio.fill", "\(cg.width) × \(cg.height)")
            }
            chip("photo.stack.fill", "\(shotCount) 张拼接")
            chip("doc.fill", byteText)
            Spacer(minLength: 0)
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showDetail.toggle() }
            } label: {
                Image(systemName: showDetail ? "chevron.up.circle.fill" : "info.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.naiPurple)
            }
            .buttonStyle(PressableStyle())
        }
        .overlay(alignment: .bottomLeading) {
            if showDetail && !seamDetail.isEmpty {
                Text("接缝位移 \(seamDetail)")
                    .font(.yayuan(11.5))
                    .foregroundStyle(Color.naiInk.opacity(0.6))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .glassCard(radius: 14)
                    .offset(y: 44)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.bottom, showDetail ? 40 : 0)
    }

    private var byteText: String {
        if resultBytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(resultBytes) / 1_048_576)
        }
        return "\(max(1, resultBytes / 1024)) KB"
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.bold))
            Text(text).font(.yayuan(12.5))
        }
        .foregroundStyle(Color.naiInk.opacity(0.78))
        .padding(.horizontal, 11).padding(.vertical, 7)
        .glassCard(radius: 15, tint: 0.04)
    }

    // MARK: Status / actions

    private var statusPill: some View {
        HStack(spacing: 9) {
            Image(systemName: resultURL == nil ? "sparkles" : "checkmark.seal.fill")
                .foregroundStyle(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                startPoint: .top, endPoint: .bottom))
                .symbolEffect(.bounce, value: status)
            Text(status)
                .font(.yayuan(14))
                .foregroundStyle(Color.naiInk.opacity(0.78))
                .contentTransition(.opacity)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .glassCard(radius: 21)
        .animation(.easeInOut(duration: 0.3), value: status)
    }

    private var pickerButton: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.title3.weight(.semibold))
                Text(result == nil ? "选择截图" : "重新选择截图")
                    .font(.yayuan(20))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 19)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .fill(LinearGradient(colors: [Color.naiPink, Color.naiPurple, Color.naiViolet],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.38), .clear],
                                             startPoint: .top, endPoint: .center))
                    RoundedRectangle(cornerRadius: 25, style: .continuous)
                        .strokeBorder(.white.opacity(0.6), lineWidth: 1)
                }
            }
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }

    private var actionRow: some View {
        HStack(spacing: 13) {
            if let url = resultURL {
                Button { saveToPhotos(url) } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down.fill")
                        .font(.yayuan(17))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 17)
                        .background(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)
                            .strokeBorder(.white.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(PressableStyle())
                ShareLink(item: url) {
                    Label("分享 PNG", systemImage: "square.and.arrow.up.fill")
                        .font(.yayuan(17))
                        .foregroundStyle(Color.naiDeep)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 17)
                        .glassCard(radius: 23, tint: 0.08)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("怎么拼最稳", systemImage: "wand.and.stars")
                .font(.yayuan(16))
                .foregroundStyle(Color.naiDeep.opacity(0.88))
            tipRow("1", "从上往下按顺序截图 每张滚动约半屏")
            tipRow("2", "相邻两张保留几行相同内容当重叠")
            tipRow("3", "一次最多选 20 张 同一台手机的截图")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(19)
        .glassCard(radius: 26)
    }

    private func tipRow(_ n: String, _ text: String) -> some View {
        HStack(spacing: 11) {
            Text(n)
                .font(.yayuan(12.5))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(LinearGradient(colors: [Color.naiPink, Color.naiPurple],
                                                         startPoint: .top, endPoint: .bottom)))
                .shadow(color: Color.naiPink.opacity(0.4), radius: 5, x: 0, y: 2)
            Text(text)
                .font(.yayuan(14))
                .foregroundStyle(Color.naiInk.opacity(0.68))
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        Text("˚✧₊+ Nai +₊✧˚ 为夜夜做的拼长图")
            .font(.yayuan(12.5))
            .foregroundStyle(Color.naiInk.opacity(0.42))
            .padding(.top, 2)
    }

    private var busyOverlay: some View {
        VStack(spacing: 15) {
            ZStack {
                Circle()
                    .stroke(Color.naiRose.opacity(0.3), lineWidth: 5)
                    .frame(width: 58, height: 58)
                ProgressView().controlSize(.large).tint(Color.naiPink)
            }
            Text("正在拼接")
                .font(.yayuan(19))
                .foregroundStyle(Color.naiDeep)
            Text(busyStage)
                .font(.yayuan(13.5))
                .foregroundStyle(Color.naiInk.opacity(0.55))
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: busyStage)
        }
        .padding(.horizontal, 48).padding(.vertical, 36)
        .glassCard(radius: 34, tint: 0.05)
        .shadow(color: Color.naiPurple.opacity(0.35), radius: 32, x: 0, y: 16)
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
