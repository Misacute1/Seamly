import Photos
import PhotosUI
import SwiftUI
import UIKit

struct HomeView: View {
    @StateObject private var batch = ScreenshotBatchStore()
    @State private var manualSelection: [PhotosPickerItem] = []
    @State private var isWorking = false
    @State private var stage = ""
    @State private var resultImage: UIImage?
    @State private var resultURL: URL?
    @State private var resultSize = ""
    @State private var alertText: String?
    @State private var alertTitle = "拼接遇到问题"
    @State private var previewRoute: StitchPreviewRoute?
    @AppStorage("autoAlign") private var alignAutomatically = true
    @AppStorage("outputFormat") private var outputType = "PNG"
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        NavigationStack {
            ZStack {
                StitchBackdrop()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 19) {
                        header
                        batchSection
                        manualSection
                        optionsSection
                        if let resultImage { resultSection(resultImage) }
                        guidance
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
                if isWorking { progressOverlay }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task { await batch.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await batch.refresh() } }
            }
            .alert(alertTitle, isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("好", role: .cancel) { alertText = nil }
            } message: { Text(alertText ?? "") }
            .fullScreenCover(item: $previewRoute) { route in
                switch route.content {
                case .screenshot(let asset, let index, let total):
                    ScreenshotPreviewView(asset: asset, title: "截图 \(index + 1) / \(total)")
                case .stitched(let image):
                    ZoomablePhotoPreview(image: image, title: "拼接结果")
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(StitchStyle.blue.gradient)
                Image(systemName: "rectangle.on.rectangle.angled")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text("StitchCap").font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(StitchStyle.ink)
                Text("截图 · 自动拼成长图").font(.system(size: 12, weight: .medium)).foregroundStyle(StitchStyle.secondaryInk)
            }
            Spacer()
            NavigationLink { HistoryView() } label: {
                Image(systemName: "square.stack")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StitchStyle.ink)
                    .frame(width: 42, height: 42)
                    .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.08)).interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("拼接历史")
        }
    }

    private var batchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("最近一批截图").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(StitchStyle.ink)
                Spacer()
                Button { Task { await batch.refresh() } } label: {
                    if batch.isLoading { ProgressView().tint(StitchStyle.blue) }
                    else {
                        Label("重新识别", systemImage: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12).frame(minHeight: 38)
                            .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.08)).interactive(), in: .capsule)
                    }
                }
                .buttonStyle(.plain)
                .disabled(batch.isLoading || isWorking)
            }
            VStack(alignment: .leading, spacing: 16) {
                if batch.assets.count >= 2 {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("找到 \(batch.assets.count) 张").font(.system(size: 18, weight: .semibold)).foregroundStyle(.primary)
                            Text(batch.dateRange).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 21, weight: .medium)).foregroundStyle(StitchStyle.blue)
                            .frame(width: 38, height: 38).background(StitchStyle.blue.opacity(0.09), in: Circle())
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(Array(batch.assets.enumerated()), id: \.element.localIdentifier) { index, asset in
                                VStack(spacing: 5) {
                                    Button {
                                        previewRoute = StitchPreviewRoute(content: .screenshot(asset, index, batch.assets.count))
                                    } label: {
                                        Group {
                                            if let thumbnail = batch.thumbnails[asset.localIdentifier] {
                                                Image(uiImage: thumbnail).resizable().scaledToFill()
                                            } else { RoundedRectangle(cornerRadius: 11).fill(.quaternary) }
                                        }
                                        .frame(width: 52, height: 74)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                                .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                                .padding(5).background(.black.opacity(0.48), in: Circle()).padding(4)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("放大查看第 \(index + 1) 张截图")
                                    Text("\(index + 1)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    HStack {
                        Spacer(minLength: 0)
                        Button { Task { await stitchRecentBatch() } } label: {
                            HStack(spacing: 9) {
                                if isWorking { ProgressView().controlSize(.small) }
                                else { Image(systemName: "bolt.fill").foregroundStyle(StitchStyle.blue) }
                                Text(isWorking ? "正在合成长图" : "一键合成这批").foregroundStyle(.primary)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.11)).interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                        Spacer(minLength: 0)
                    }
                } else if batch.authorization == .denied || batch.authorization == .restricted {
                    ContentUnavailableView {
                        Label("需要相册权限", systemImage: "photo.badge.exclamationmark")
                    } description: {
                        Text("允许 StitchCap 读取截图后，就能自动识别最近一批。")
                    } actions: {
                        Button("打开系统设置") {
                            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                            UIApplication.shared.open(url)
                        }.buttonStyle(.borderedProminent).tint(StitchStyle.blue)
                    }
                } else {
                    HStack(spacing: 13) {
                        Image(systemName: batch.isLoading ? "hourglass" : "rectangle.stack.badge.plus")
                            .font(.system(size: 22, weight: .medium)).foregroundStyle(StitchStyle.blue)
                            .frame(width: 48, height: 48).background(StitchStyle.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(batch.isLoading ? "正在查找截图" : "还没找到连续截图")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                            Text("连续截几张屏幕，回来后自动识别")
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                }
            }
            .padding(15)
            .stitchCard(radius: 21)
        }
    }

    private var manualSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("手动拼接").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(StitchStyle.ink)
                Spacer()
                Text("自动识别失败时使用").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                PhotosPicker(selection: $manualSelection, maxSelectionCount: 20,
                             selectionBehavior: .ordered, matching: .images) {
                    Label(manualSelection.isEmpty ? "从相册选择截图" : "已选 \(manualSelection.count) 张截图", systemImage: "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StitchStyle.blue)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.07)).interactive(), in: .rect(cornerRadius: 15))
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                if manualSelection.count >= 2 {
                    Button { Task { await stitchManualSelection() } } label: {
                        Text("拼接所选截图").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(StitchStyle.ink).frame(maxWidth: .infinity, minHeight: 44)
                            .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.1)).interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                }
                Text("最多 20 张 · 按选择顺序拼接").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(14)
            .stitchCard(radius: 21)
        }
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("拼接设置").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(StitchStyle.ink)
            VStack(spacing: 0) {
                Toggle(isOn: $alignAutomatically) {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("自动对齐重叠内容").font(.system(size: 15, weight: .semibold))
                            Text("识别相邻截图的相同区域，减少错位").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "align.vertical.center").foregroundStyle(StitchStyle.blue) }
                }
                .tint(StitchStyle.blue)
                .padding(.vertical, 14)
                Divider()
                HStack {
                    Label("导出格式", systemImage: "square.and.arrow.down").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Picker("导出格式", selection: $outputType) {
                        Text("PNG").tag("PNG")
                        Text("JPG").tag("JPG")
                    }
                    .pickerStyle(.segmented).frame(width: 126)
                }
                .padding(.vertical, 13)
            }
            .padding(.horizontal, 14)
            .stitchCard(radius: 21)
        }
    }

    private func resultSection(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("拼接完成").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(StitchStyle.ink)
                Spacer()
                Text(resultSize).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            VStack(spacing: 14) {
                Button { previewRoute = StitchPreviewRoute(content: .stitched(image)) } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 340)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .frame(maxWidth: .infinity)
                        Label("点按放大", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule()).padding(10)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏预览拼接长图")
                if let resultURL {
                    HStack(spacing: 10) {
                        ShareLink(item: resultURL) {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glassEffect(.clear.interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        Button { Task { await saveToPhotos(resultURL) } } label: {
                            Label("保存到照片", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glassEffect(.clear.tint(StitchStyle.blue.opacity(0.1)).interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.system(size: 14, weight: .semibold))
                }
            }
            .padding(16)
            .stitchCard(radius: 21)
        }
    }

    private var guidance: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "lightbulb.fill").foregroundStyle(StitchStyle.blue)
            Text("连续滚动时保留几行重叠内容，按从上到下的顺序截图，自动对齐会更准确。")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private var progressOverlay: some View {
        ZStack {
            Color.black.opacity(0.12).ignoresSafeArea()
            VStack(spacing: 15) {
                ProgressView().controlSize(.large).tint(StitchStyle.blue)
                Text(stage).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("正在本机处理截图").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 30).padding(.vertical, 25)
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(uiColor: .systemBackground))
                } else {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.regularMaterial)
                }
            }
        }
        .transition(.opacity)
    }

    private func stitchRecentBatch() async {
        guard !isWorking else { return }
        isWorking = true
        stage = "读取最近截图…"
        defer { isWorking = false }
        do {
            let images = try await batch.originalImages()
            try await createStitch(images)
        } catch { alertText = error.localizedDescription }
    }

    private func stitchManualSelection() async {
        guard !isWorking, manualSelection.count >= 2 else { return }
        isWorking = true
        stage = "读取所选截图…"
        defer { isWorking = false }
        do {
            var images: [CGImage] = []
            for (index, item) in manualSelection.enumerated() {
                stage = "读取第 \(index + 1) / \(manualSelection.count) 张…"
                guard let data = try await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw StitchInputError.unreadableImage
                }
                images.append(image)
            }
            try await createStitch(images)
        } catch { alertText = error.localizedDescription }
    }

    private func createStitch(_ images: [CGImage]) async throws {
        stage = "识别重叠并拼接…"
        let align = alignAutomatically
        let stitched = try await Task.detached(priority: .userInitiated) {
            try StitchEngine.combine(images, align: align)
        }.value
        stage = "保存长图…"
        let uiImage = UIImage(cgImage: stitched.image)
        guard let data = outputType == "JPG" ? uiImage.jpegData(compressionQuality: 0.96) : uiImage.pngData() else {
            throw StitchInputError.renderFailed
        }
        let url = try StitchHistory.save(data, fileExtension: outputType.lowercased())
        resultImage = uiImage
        resultURL = url
        resultSize = "\(stitched.image.width) × \(stitched.image.height) · \(images.count) 张"
    }

    private func saveToPhotos(_ url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            alertText = "没有照片图库的添加权限，请在系统设置中允许保存。"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
            alertTitle = "已保存到照片"
            alertText = "长图已保存到系统照片图库。"
        } catch {
            alertTitle = "保存失败"
            alertText = error.localizedDescription
        }
    }
}
