import Photos
import PhotosUI
import SwiftUI
import UIKit
import UserNotifications

struct HomeView: View {
    @StateObject private var batch = ScreenshotBatchStore()
    @State private var manualSelection: [PhotosPickerItem] = []
    @State private var isWorking = false
    @State private var isSavingToPhotos = false
    @State private var stage = ""
    @State private var resultImage: UIImage?
    @State private var resultURL: URL?
    @State private var resultSize = ""
    @State private var alertText: String?
    @State private var alertTitle = "拼接遇到问题"
    @State private var previewRoute: SeamPreviewRoute?
    @State private var showSettings = false
    @State private var progress = 0.0
    @State private var seamDetail = ""
    @State private var showSeamDetail = false
    @State private var showShortcutHelp = false
    @State private var copiedShortcutURL = false
    @State private var copiedSealURL = false
    @State private var sourceImages: [CGImage] = []
    @State private var seamShifts: [Double] = []
    @State private var seamOriginalShifts: [Double] = []
    @State private var seamSignatures: [SeamEngine.Signature?] = []
    @State private var seamBars: [(top: Int, bottom: Int)?] = []
    @State private var resultCountLabel = ""
    @State private var seamAdjustTask: Task<Void, Never>?
    @State private var seamRenderGeneration = 0
    @State private var lastAction: LastAction?
    @State private var manualSignature = ""
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var recordingStatus = ""
    @State private var isRefreshing = false
    @State private var refreshPending = false
    @State private var pendingManualStitch = false
    @State private var chrome = ScrollChromeTracker()
    @State private var backgroundPickerItem: PhotosPickerItem?
    @State private var settingsBackgroundImage: UIImage?
    @AppStorage("customBackgroundRevision") private var customBackgroundRevision = 0
    @AppStorage("customBackgroundBlur") private var customBackgroundBlur = 18.0
    // Long-press selects on press; the Button action still fires on release.
    // Remember that press so its release tap is swallowed instead of toggling off.
    @State private var longPressTapGuard: (id: String, at: Date)?
    /// Carries the exact inputs that failed: retry used to re-read
    /// the current batch/selection, so a refresh or re-pick between
    /// failure and tapping 重试 silently stitched a different set
    /// of screenshots than the one that failed.
    private enum LastAction {
        case batch([PHAsset])
        case manual([PhotosPickerItem])
    }
    @AppStorage("autoAlign") private var alignAutomatically = true
    @AppStorage("outputFormatV2") private var outputType = "PNG"
    @AppStorage("autoStitchOnOpenV2") private var autoStitchOnOpen = false
    @AppStorage("lastAutoStitchedBatchSignature") private var lastAutoStitchedBatchSignature = ""
    @Environment(\.scenePhase) private var scenePhase
    private var batchAssetIDs: [String] { batch.assets.map(\.localIdentifier) }

    var body: some View {
        NavigationStack {
            ZStack {
                SeamBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        batchPanel
                        if let resultImage { resultPanel(resultImage) }
                        toolsPanel
#if !SEAMLY_PLUGIN
                        recordingPanel
#endif
                        Text("连续截图时保留几行重叠内容，拼接会更准确。")
                            .font(.seam(13))
                            .foregroundStyle(SeamStyle.secondaryInk)
                            .padding(.horizontal, 4)
                        bottomLinks
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 56)
                    .padding(.bottom, 92)
                    // Cascade ink to labels with no explicit
                    // colour (they inherited system black even
                    // over a custom pink background).
                    .foregroundStyle(SeamStyle.ink)
                }
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { oldOffset, newOffset in
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        chrome.update(oldOffset: oldOffset, newOffset: newOffset)
                    }
                }
                // Single floating square glass button: browsing down
                // hides it, scrolling back up shows it again.
                if chrome.visible {
                    NavigationLink { HistoryView() } label: {
                        // 52pt hit area around the 48pt square:
                        // the bare label was the whole target.
                        FloatingSquareButtonLabel(icon: "clock.arrow.circlepath")
                            .frame(width: 52, height: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("拼接历史")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 20)
                    .padding(.bottom, 28)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
                if isWorking { progressOverlay }
            }
            .sensoryFeedback(.success, trigger: resultURL)
            .sensoryFeedback(.selection, trigger: selectedIDs.count)
            .environment(\.colorScheme, .light)
            .toolbar(.hidden, for: .navigationBar)
            .task { await refreshAndMaybeAutoStitch() }
            .onChange(of: batchAssetIDs) { _, ids in
                // Batch refreshed under an active selection: stale ids
                // inflated the 已选 count and made the eraser act on
                // screenshots no longer on screen.
                selectedIDs.formIntersection(ids)
                // Batch emptied while selecting: both header buttons
                // disable on an empty batch, so selection mode could
                // never be exited and the next batch arrived already
                // in 选取 mode.
                if ids.isEmpty { isSelecting = false }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await refreshAndMaybeAutoStitch() } }
            }
            .alert(alertTitle, isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                if lastAction != nil && alertTitle == "拼接遇到问题" {
                    Button("重试") {
                        alertText = nil
                        Task {
                            switch lastAction {
                            case .batch(let assets): await stitchRecentBatch(snapshot: assets)
                            case .manual(let items): await stitchManualSelection(items: items)
                            case nil: break
                            }
                        }
                    }
                }
                Button("好", role: .cancel) { alertText = nil }
            } message: { Text(alertText ?? "") }
            .sheet(isPresented: $showSettings) { settingsSheet }
            .onChange(of: backgroundPickerItem) { _, item in
                guard let item else { return }
                Task {
                    // A slow first pick must not overwrite a
                    // second pick that already saved: check this
                    // pick is still the current one before saving,
                    // not just before clearing/alerting below.
                    // Decode + downscale + JPEG encode off the
                    // main actor: save() ran inline here and
                    // froze the settings sheet (and the whole
                    // home behind it) on a large pick.
                    let saved: Bool
                    if let data = try? await item.loadTransferable(type: Data.self),
                       backgroundPickerItem == item {
                        let jpeg = await Task.detached(priority: .userInitiated) {
                            SeamBackgroundStore.preparedJPEG(data)
                        }.value
                        // Write only if still the current pick:
                        // encoding took real time, and landing
                        // now could overwrite a second pick.
                        saved = jpeg.map {
                            backgroundPickerItem == item
                                && SeamBackgroundStore.writePrepared($0)
                        } ?? false
                    } else {
                        saved = false
                    }
                    if saved, backgroundPickerItem == item {
                        customBackgroundRevision += 1
                    } else if backgroundPickerItem == item {
                        // Silent failure looked like the picker did
                        // nothing at all.
                        alertTitle = "背景没保存上"
                        alertText = "这张图片读取或保存失败，换一张试试。"
                    }
                    // Only clear our own pick: a second pick made while
                    // the first was loading must not be wiped by it.
                    // Compare the item itself, not its identifier:
                    // two picks can both have a nil identifier,
                    // and nil == nil let the first pick's cleanup
                    // wipe the second pick before it loaded.
                    if backgroundPickerItem == item {
                        backgroundPickerItem = nil
                    }
                }
            }
            .onChange(of: manualSelection) { _, items in
                // build21 behaviour: choosing 2+ screenshots starts stitching.
                // Dropping below 2 clears the signature: deselecting
                // to one shot and re-picking the same pair used to
                // match the stale signature and never auto-stitch.
                // Items without identifiers get no dedupe at all
                // instead of an empty signature that blocked every
                // auto-stitch.
                guard items.count >= 2 else { manualSignature = ""; return }
                // Any identifier-less item disables dedupe, not
                // just all of them: compactMap dropped the nils,
                // so [A, nil] and [A, different-nil] produced
                // the same signature "A" and the second pick
                // never auto-stitched.
                let identifiers = items.map(\.itemIdentifier)
                if identifiers.contains(where: { $0 == nil }) {
                    manualSignature = ""
                } else {
                    let signature = identifiers.compactMap { $0 }
                        .joined(separator: "|")
                    guard signature != manualSignature else { return }
                    manualSignature = signature
                }
                if isWorking {
                    // Picking photos mid-stitch used to be dropped
                    // with no retry once the current job finished.
                    pendingManualStitch = true
                    return
                }
                Task { await stitchManualSelection() }
            }
            .fullScreenCover(item: $previewRoute) { route in
                switch route.content {
                case .screenshots(let assets, let index, let thumbnails):
                    ScreenshotPreviewView(assets: assets, initialIndex: index, thumbnails: thumbnails,
                                          onClose: { previewRoute = nil })
                case .seamed(let image, let url, let seams):
                    SeamResultPreviewView(image: image, fileURL: url, seamDetail: seams,
                                              onClose: { previewRoute = nil })
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                HStack(spacing: 8) {
#if SEAMLY_PLUGIN
                    if let brand = SeamlyPluginResources.brandIcon {
                        Image(uiImage: brand)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "rectangle.stack.fill")
                            .font(.seam(26))
                            .foregroundStyle(SeamStyle.pink)
                            .frame(width: 34, height: 34)
                    }
#else
                    Image("BrandIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 34, height: 34)
#endif
                    Text("Seamly").font(.seam(26)).seamReadableShadow()
                    Image(systemName: "sparkle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(LinearGradient(
                            colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                     Color(red: 0.62, green: 0.50, blue: 0.98)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .foregroundStyle(SeamStyle.ink)
                Spacer()
                // History lives on the single floating square button
                // (scroll down hides, scroll up shows); no duplicate
                // header circle.
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("拼图")
                    .font(.seam(36))
                    .tracking(-1.2)
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .leading, endPoint: .trailing))
                Text("识别连续截图，合成为一张长图")
                    .font(.seam(15))
                    .foregroundStyle(SeamStyle.secondaryInk)
                    .seamReadableShadow()
            }
        }
    }

    private var batchPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        SeamSectionTitle(title: "最近一批")
                        if !batch.assets.isEmpty {
                            Text("\(batch.assets.count) 张")
                                .font(.seam(12))
                                .foregroundStyle(LinearGradient(
                                    colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                             Color(red: 0.58, green: 0.42, blue: 0.96)],
                                    startPoint: .leading, endPoint: .trailing))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .glassEffect(.clear, in: .capsule)
                                .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                        }
                    }
                    if batch.assets.count >= 2 {
                        Text(batch.dateRange).font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    } else if batch.assets.count == 1 {
                        Text("只剩一张，再截一张就能合成").font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    } else {
                        Text("自动从相册识别").font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    Button { toggleSelecting() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
                                .font(.seam(15))
                            Text(isSelecting ? (selectedIDs.isEmpty ? "完成" : "已选 \(selectedIDs.count)") : "选取")
                                .font(.seam(14))
                        }
                        .foregroundStyle(isSelecting ? Color.white : SeamStyle.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background {
                            // 粉紫 gradient, not system blue: this
                            // was the last blue control on the home.
                            if isSelecting {
                                Capsule().fill(LinearGradient(
                                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                                    startPoint: .leading, endPoint: .trailing))
                            }
                        }
                        .glassEffect(.clear.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking || batch.assets.isEmpty)
                    .accessibilityLabel(isSelecting ? "完成选取" : "选取图片")
                    Button { eraseSelectedOrClear() } label: {
                        Image(systemName: "eraser")
                            .font(.seam(15))
                            .foregroundStyle(selectedIDs.isEmpty ? SeamStyle.ink : Color.white)
                            .frame(width: 38, height: 38)
                            .background(selectedIDs.isEmpty ? Color.clear : Color.red, in: Circle())
                            .glassEffect(.clear.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking || batch.assets.isEmpty)
                    .accessibilityLabel(selectedIDs.isEmpty ? "清除当前批次" : "清除选中的图片")
                }
            }

            // Show the strip at one shot too: erasing down to a
            // single screenshot hid it entirely (empty-state card
            // instead), so it could not be previewed, selected or
            // erased except by clearing everything.
            if !batch.assets.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(batch.assets.enumerated()), id: \.element.localIdentifier) { index, asset in
                            VStack(spacing: 6) {
                                Button {
                                    if let guardPress = longPressTapGuard,
                                       guardPress.id == asset.localIdentifier,
                                       // The release tap fires right
                                       // after the long press ends;
                                       // a 5s guard also swallowed a
                                       // genuine tap when the press
                                       // had dragged off the button
                                       // and no release tap ever came.
                                       Date().timeIntervalSince(guardPress.at) < 1.0 {
                                        longPressTapGuard = nil
                                    } else if isSelecting { toggleSelected(asset.localIdentifier) }
                                    else { previewRoute = SeamPreviewRoute(content: .screenshots(batch.assets, index, batch.thumbnails)) }
                                } label: {
                                    Group {
                                        if let thumbnail = batch.thumbnails[asset.localIdentifier] {
                                            Image(uiImage: thumbnail).resizable().scaledToFit()
                                        } else {
                                            ZStack {
                                                LinearGradient(colors: [Color(red: 0.98, green: 0.88, blue: 0.93),
                                                                        Color(red: 0.90, green: 0.88, blue: 0.99)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                                Image(systemName: "photo")
                                                    .font(.system(size: 20))
                                                    .foregroundStyle(SeamStyle.pink.opacity(0.55))
                                            }
                                        }
                                    }
                                    .frame(width: thumbnailWidth(for: asset),
                                           height: thumbnailHeight(for: asset))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        if selectedIDs.contains(asset.localIdentifier) {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(LinearGradient(
                                                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing),
                                                    lineWidth: 3)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if isSelecting {
                                            Image(systemName: selectedIDs.contains(asset.localIdentifier) ? "checkmark.circle.fill" : "circle")
                                                .font(.seam(24))
                                                .foregroundStyle(selectedIDs.contains(asset.localIdentifier) ? SeamStyle.pink : Color.white)
                                                .background(Circle().fill(Color.black.opacity(0.25)))
                                                .padding(6)
                                        }
                                    }
                                    .scaleEffect(selectedIDs.contains(asset.localIdentifier) ? 0.97 : 1)
                                    .animation(.easeInOut(duration: 0.15), value: selectedIDs)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                    // Long-press only enters selection and selects;
                                    // it never deselects. Guard the release tap.
                                    longPressTapGuard = (asset.localIdentifier, Date())
                                    if !isSelecting { isSelecting = true }
                                    selectedIDs.insert(asset.localIdentifier)
                                })
                                .accessibilityLabel(isSelecting ? "选取第 \(index + 1) 张截图" : "查看第 \(index + 1) 张截图")
                                Text("\(index + 1)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(SeamStyle.secondaryInk)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .glassEffect(.clear, in: .capsule)
                                    .overlay(Capsule().strokeBorder(
                                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                       startPoint: .leading, endPoint: .trailing),
                                        lineWidth: 1))
                                // Reorder in selection mode: the
                                // store's move() had no UI at all,
                                // so a batch shot bottom-up (or one
                                // shot out of place) could only be
                                // erased and re-shot. Long-press
                                // already enters selection, so the
                                // arrows live there instead of
                                // fighting it with a drag gesture.
                                if isSelecting {
                                    HStack(spacing: 8) {
                                        Button { batch.move(from: index, by: -1) } label: {
                                            Image(systemName: "chevron.left")
                                                .font(.system(size: 12, weight: .bold))
                                                .frame(width: 34, height: 30)
                                        }
                                        .disabled(index == 0)
                                        .opacity(index == 0 ? 0.35 : 1)
                                        .accessibilityLabel("第 \(index + 1) 张前移")
                                        Button { batch.move(from: index, by: 1) } label: {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 12, weight: .bold))
                                                .frame(width: 34, height: 30)
                                        }
                                        .disabled(index == batch.assets.count - 1)
                                        .opacity(index == batch.assets.count - 1 ? 0.35 : 1)
                                        .accessibilityLabel("第 \(index + 1) 张后移")
                                    }
                                    .foregroundStyle(LinearGradient(
                                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                                        startPoint: .leading, endPoint: .trailing))
                                    .buttonStyle(.plain)
                                    .glassEffect(.clear.interactive(), in: Capsule())
                                    .overlay(Capsule().strokeBorder(
                                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                       startPoint: .leading, endPoint: .trailing),
                                        lineWidth: 1))
                                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                if batch.assets.count >= 2 {
                    Button { Task { await stitchRecentBatch() } } label: {
                        GlassActionLabel(title: isWorking ? "正在合成长图" : "合成这批截图", icon: "bolt.fill", loading: isWorking)
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                } else {
                    // One shot left: no stitch button (it would
                    // only error), a hint capsule instead.
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(LinearGradient(
                                colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                         Color(red: 0.62, green: 0.50, blue: 0.98)],
                                startPoint: .leading, endPoint: .trailing))
                        Text("再连续截一张，就能合成长图")
                            .font(.seam(13)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassEffect(.clear, in: .capsule)
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                       startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1))
                }
            } else if batch.authorization == .denied || batch.authorization == .restricted {
                VStack(alignment: .leading, spacing: 12) {
                    Label("需要相册权限", systemImage: "photo.badge.exclamationmark")
                        .font(.seam(17))
                    Text("允许读取照片后，就能自动找出最近一批截图。")
                        .font(.seam(15)).foregroundStyle(SeamStyle.secondaryInk)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        GlassActionLabel(title: "打开系统设置", icon: "gearshape")
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.seam(25))
                        .foregroundStyle(LinearGradient(
                            colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                     Color(red: 0.58, green: 0.42, blue: 0.96)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 52, height: 52)
                        .glassEffect(.clear, in: .circle)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(batch.isLoading ? "正在查找截图" : "还没有连续截图")
                            .font(.seam(16))
                        // Limited photo access only exposes the
                        // hand-picked subset: new screenshots are
                        // invisible to the batch scan, which read
                        // as "auto-recognition is broken" with no
                        // hint why. Say so where the empty state is.
                        Text(batch.authorization == .limited
                             ? "相册是有限访问，新截图不在可选范围里就识别不到，可在系统设置改成全部照片"
                             : "连续截几张屏幕，回来后自动识别")
                            .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            ForEach(["保留几行重叠", "一分钟内连截"], id: \.self) { hint in
                                Text(hint)
                                    .font(.seam(11))
                                    .foregroundStyle(SeamStyle.secondaryInk)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .glassEffect(.clear, in: .capsule)
                                    .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
        }
        .padding(18)
        .seamCard(radius: 28)
    }

    private func toggleSelecting() {
        isSelecting.toggle()
        if !isSelecting { selectedIDs = [] }
    }

    private func toggleSelected(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func eraseSelectedOrClear() {
        if selectedIDs.isEmpty {
            clearAll()
        } else {
            batch.remove(ids: selectedIDs)
            selectedIDs = []
            isSelecting = false
        }
    }

    private func clearAll() {
        // A seam-adjust render in flight must not resurrect the
        // result panel after the user just cleared everything.
        seamAdjustTask?.cancel()
        seamRenderGeneration += 1
        isSelecting = false
        selectedIDs = []
        batch.clear()
        manualSelection = []
        manualSignature = ""
        resultImage = nil
        resultURL = nil
        resultSize = ""
        sourceImages = []
        seamShifts = []
        seamOriginalShifts = []
        seamSignatures = []
        seamBars = []
        resultCountLabel = ""
        seamDetail = ""
        showSeamDetail = false
        lastAction = nil
    }

    private func thumbnailWidth(for asset: PHAsset) -> CGFloat {
        guard asset.pixelHeight > 0 else { return 100 }
        let aspect = CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight)
        // Floor 48, not 94: a narrow tall shot (aspect 0.25)
        // sat as a 52pt image centred in a 94pt frame, 42pt of
        // empty glass with the selection border drawn around
        // the empty area (the landscape mirror of this was
        // fixed in thumbnailHeight). Phone shots (aspect
        // ~0.46, width 96) are unchanged.
        return min(170, max(48, 208 * aspect))
    }

    /// Height follows the shot's aspect at the strip width: a
    /// landscape batch (aspect ~2.2, width capped at 170) sat in
    /// a fixed 208pt frame as a 78pt image floating in 130pt of
    /// empty glass, with the selection border drawn around the
    /// empty area instead of the shot.
    private func thumbnailHeight(for asset: PHAsset) -> CGFloat {
        guard asset.pixelWidth > 0, asset.pixelHeight > 0 else { return 208 }
        let aspect = CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight)
        return min(208, thumbnailWidth(for: asset) / aspect)
    }

    private var toolsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            SeamSectionTitle(title: "更多工具")
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    PhotosPicker(selection: $manualSelection, maxSelectionCount: 20,
                                 selectionBehavior: .ordered, matching: .images) {
                        DashboardTile(icon: "photo.on.rectangle", title: "手动选图",
                                      subtitle: manualSelection.isEmpty ? "从相册选择" : "已选 \(manualSelection.count) 张")
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                    .overlay(alignment: .topLeading) {
                        if manualSelection.count >= 2 {
                            // Count badge: the subtitle alone was easy
                            // to miss once the clear button appeared.
                            Text("\(manualSelection.count)")
                                .font(.seam(12))
                                .foregroundStyle(.white)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(LinearGradient(
                                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.65), lineWidth: 1))
                                .padding(10)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    if !manualSelection.isEmpty {
                        Button {
                            manualSelection = []
                            manualSignature = ""
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.seam(14))
                                .foregroundStyle(SeamStyle.pink)
                                .frame(width: 34, height: 34)
                                .glassEffect(.clear.interactive(), in: .circle)
                                .overlay(Circle().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    lineWidth: 1))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                        .padding(10)
                        .accessibilityLabel("清除重选")
                    }
                }
                .frame(maxWidth: .infinity)
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showSeamDetail.toggle() }
                } label: {
                    DashboardTile(icon: "rectangle.split.2x1", title: "接缝调整",
                                  subtitle: seamShifts.isEmpty ? "拼接后可调" : "位移 \(seamDetail)",
                                  expanded: showSeamDetail)
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 12) {
                Button {
                    // Copied labels must not stick forever: reopening
                    // the panel still said 已复制 from last time.
                    copiedSealURL = false
                    copiedShortcutURL = false
                    withAnimation(.easeInOut(duration: 0.25)) { showShortcutHelp.toggle() }
                } label: {
                    DashboardTile(icon: "bolt.circle", title: "快捷指令", subtitle: "一键自动拼接",
                                  expanded: showShortcutHelp)
                }
                .buttonStyle(.plain)
                Button { showSettings = true } label: {
                    DashboardTile(icon: "slider.horizontal.3", title: "拼图设置", subtitle: "对齐与格式")
                }
                .buttonStyle(.plain)
            }
            if showSeamDetail {
                if seamShifts.isEmpty {
                    Text("先拼接一次截图，这里就能拖动滑杆调整接缝。")
                        .font(.seam(15)).foregroundStyle(SeamStyle.secondaryInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .seamCard(radius: 18)
                } else {
                    seamAdjustPanel
                }
            }
            if showShortcutHelp {
                shortcutHelpPanel
            }
            if manualSelection.count == 1 {
                Text("再选一张截图就能拼接。")
                    .font(.seam(14)).foregroundStyle(SeamStyle.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            if manualSelection.count >= 2 {
                Button { Task { await stitchManualSelection() } } label: {
                    GlassActionLabel(title: "拼接所选截图", icon: "square.stack", loading: isWorking)
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
            }
        }
    }

#if !SEAMLY_PLUGIN
    private var recordingPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            SeamSectionTitle(title: "录屏拼长图")
            HStack(alignment: .center, spacing: 14) {
                BroadcastPickerButton()
                    .frame(width: 52, height: 52)
                    .glassEffect(.clear.interactive(), in: .circle)
                    .overlay(Circle().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.60),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.60)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2))
                VStack(alignment: .leading, spacing: 4) {
                    Text("点左边按钮开始录屏").font(.seam(16))
                    Text("切到要拼的页面慢慢往下滚，滚完点顶部红条停止，再回到 Seamly 就自动拼成长图。")
                        .font(.seam(13)).foregroundStyle(SeamStyle.secondaryInk)
                }
                Spacer()
            }
            .padding(16)
            .seamCard(radius: 18)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "record.circle")
                    .font(.system(size: 15, weight: .semibold))
                    // State at a glance: warning statuses (⚠️
                    // signing/container problems) read orange,
                    // a live recording pulses, idle stays the
                    // usual 粉紫. The icon was identical for all
                    // three, so a broken chain looked like a
                    // healthy idle panel.
                    .foregroundStyle(LinearGradient(
                        colors: recordingStatus.contains("⚠️")
                            ? [Color(red: 0.96, green: 0.55, blue: 0.20),
                               Color(red: 0.92, green: 0.36, blue: 0.30)]
                            : [Color(red: 0.92, green: 0.36, blue: 0.62),
                               Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .symbolEffect(.pulse, options: .repeating,
                                  isActive: recordingStatus.contains("进行中"))
                    .padding(.top, 1)
                // Placeholder until onAppear fills the real
                // status: calling recordingStatusText() here ran
                // its directory/heartbeat scans inside body on
                // the first render.
                Text(recordingStatus.isEmpty ? "正在检查录屏状态…" : recordingStatus)
                    .font(.seam(13))
                    .foregroundStyle(SeamStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    Task { await refreshAndMaybeAutoStitch() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                        Text("检查录屏").font(.seam(13))
                    }
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .leading, endPoint: .trailing))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassEffect(.clear.interactive(), in: .capsule)
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                       startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                .opacity(isWorking ? 0.55 : 1)
            }
            // Same liquid-glass card as the picker row above; the
            // status line floated bare on the backdrop before.
            .padding(.horizontal, 14).padding(.vertical, 12)
            .seamCard(radius: 16)
        }
        .onAppear { recordingStatus = recordingStatusText() }
    }

    private func recordingStatusText() -> String {
        // Always say exactly where the chain stands; a silent panel left
        // the user guessing whether recording even started. The bundle id
        // line exposes signer rewrites (explicit-ID certificates) in a
        // screenshot without any extra tooling.
        let mainID = Bundle.main.bundleIdentifier ?? "?"
        let embedded = RecordingStitch.embeddedExtensionIDs
        if !embedded.contains(RecordingStitch.extensionBundleID) {
            let found = embedded.isEmpty ? "无" : embedded.joined(separator: "、")
            return "⚠️ 包里没有录屏扩展（找到：\(found)），签名时扩展被去掉了或包名被改。主包名：\(mainID)。签名要保留扩展，扩展包名须以主包名为前缀。"
        }
        guard RecordingStitch.containerAvailable else {
            return "⚠️ 共享容器不可用：签名给的组（\(RecordingStitch.appGroupCandidates.joined(separator: "、"))）都打不开，主软件和扩展要勾同一个 App Group。主包名：\(mainID)。"
        }
        let snapshot = RecordingStitch.statusSnapshot()
        guard let beat = snapshot.heartbeat else {
            return "扩展还没被拉起过：点左边按钮，在系统弹窗里选「拼图录屏」开始录。录过还没这行变化，就是签名把扩展挡住了。当前组：\(RecordingStitch.appGroup)。主包名：\(mainID)。"
        }
        if let info = snapshot.latest {
            // A static screen mid-recording leaves the manifest
            // stale; that read as 待拼接 here (and used to stitch
            // + delete the live session). Fresh heartbeat = live.
            if snapshot.live {
                return "录屏进行中：已录 \(info.frameCount) 帧，滚完停止后回 Seamly 自动拼接。"
            }
            if info.finished || info.age > 20 || info.age < -20 {
                return "有录屏待拼接：\(info.frameCount) 帧，点检查录屏。"
            }
            return "录屏进行中或刚停止：已录 \(info.frameCount) 帧。"
        }
        let mins = max(0, Int(beat.age / 60))
        return "扩展上次运行在 \(mins) 分钟前（阶段 \(beat.stage)，\(beat.frames) 帧\(beat.writeFailures > 0 ? "，写失败 \(beat.writeFailures) 次" : "")），暂无待拼接录屏。"
    }

    private func stitchPendingRecording(_ session: RecordingStitch.PendingSession) async {
        guard !isWorking else { return }
        isWorking = true
        progress = 0.1
        stage = "读取录屏画面…"
        defer { isWorking = false }
        do {
            var images = try await Task.detached(priority: .userInitiated) {
                try RecordingStitch.loadFrames(session)
            }.value
            // A long fast scroll can exceed the single-image output
            // cap; discarding the session then lost the whole
            // recording. Thin frames evenly (keeping first/last)
            // and retry instead of failing terminally. The thin
            // target is sized from the error's actual output
            // height: halving dropped half the frames (steps
            // doubled, overlap at risk) even when the output was
            // only just over the cap, and a 3-4 frame recording
            // over the cap failed outright with no retry at all.
            // Simulated (884 wide, cap height 90497): 80 frames /
            // 95000px thins to 72, not 40; 4 frames thins to 3.
            while true {
                do {
                    try await createSeam(images, keepFirstIfBroken: false, recording: true)
                    break
                } catch SeamInputError.outputTooLarge(let width, let height, _)
                    where images.count > 2 {
                    let frameHeight = images[0].height
                    let maxHeight = 80_000_000 / max(width, 1)
                    let fraction = height > frameHeight
                        ? Double(maxHeight - frameHeight) / Double(height - frameHeight)
                        : 0.5
                    let target = max(2, min(images.count - 1,
                        1 + Int(Double(images.count - 1) * fraction * 0.95)))
                    let stride = Double(images.count - 1) / Double(target - 1)
                    images = (0..<target).map {
                        images[Int((Double($0) * stride).rounded())]
                    }
                    stage = "长图太长，抽帧重试…"
                }
            }
            RecordingStitch.discard(session)
            var savedNote = "已存入拼接历史"
            if let resultURL { savedNote = await saveToPhotosSilently(resultURL) }
            await AutoSeamService.notify(
                title: "Seamly 录屏拼接完成",
                body: "长图 \(resultSize)，\(savedNote)。")
        } catch {
            // Drop failed sessions: keeping them retried on every
            // foreground and popped the failure alert forever.
            RecordingStitch.discard(session)
            await AutoSeamService.notify(
                title: "Seamly 录屏拼接失败", body: error.localizedDescription)
            showError(error, retryable: false)
        }
        // Photos picked while the recording stitched queued a
        // pending manual stitch; only the batch/manual paths
        // drained that queue, so the pick sat unstitched until
        // some later job happened to run.
        await runPendingManualStitch()
    }
#endif

    private var bottomLinks: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                if let url = URL(string: "https://github.com/Misacute1/Seamly") {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.seam(15))
                    Text("GitHub").font(.seam(16))
                    Image(systemName: "arrow.up.right")
                        .font(.seam(11))
                        .foregroundStyle(SeamStyle.tertiaryInk)
                }
                .foregroundStyle(SeamStyle.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .glassEffect(.clear.interactive(), in: .capsule)
                .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开 GitHub 仓库")
            Button {
                let qqURL = URL(string: "mqqwpa://im/chat?chat_type=wpa&uin=2538678657&version=1&src_type=web&web_src=oicqzone.com")
                if let qqURL, UIApplication.shared.canOpenURL(qqURL) {
                    UIApplication.shared.open(qqURL)
                } else if let webURL = URL(string: "https://wpa.qq.com/msgrd?v=3&uin=2538678657&site=qq&menu=yes") {
                    UIApplication.shared.open(webURL)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.seam(15))
                    Text("QQ").font(.seam(16))
                    Image(systemName: "arrow.up.right")
                        .font(.seam(11))
                        .foregroundStyle(SeamStyle.tertiaryInk)
                }
                .foregroundStyle(SeamStyle.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .glassEffect(.clear.interactive(), in: .capsule)
                .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开 QQ 联系")
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Toggle(isOn: $alignAutomatically) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动对齐重叠内容")
                        Text("识别相邻截图的相同区域，减少错位")
                            .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                }
                .tint(SeamStyle.pink)
                .listRowBackground(SeamStyle.rowBackground)
                Toggle(isOn: $autoStitchOnOpen) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("打开时自动拼接最近一批")
                        Text("配合 Seal 空间客应用等只能打开软件的捷径：打开即自动拼好存相册，同一批不会重复拼")
                            .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                }
                .tint(SeamStyle.pink)
                .listRowBackground(SeamStyle.rowBackground)
                Picker("导出格式", selection: $outputType) {
                    Text("PNG").tag("PNG")
                    Text("JPG").tag("JPG")
                }
                .tint(SeamStyle.pink)
                .listRowBackground(SeamStyle.rowBackground)
                Section {
                    PhotosPicker(selection: $backgroundPickerItem, matching: .images) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo")
                                .font(.seam(15))
                            Text(customBackgroundRevision > 0 ? "更换背景图片" : "选择背景图片")
                        }
                        .foregroundStyle(SeamStyle.ink)
                    }
                    if let settingsBackgroundImage {
                        // Preview the stored background right in
                        // settings: choosing one gave no visual
                        // confirmation here, only the backdrop
                        // behind the sheet changing.
                        Image(uiImage: settingsBackgroundImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 72)
                            // Preview the frost, not just the
                            // picture: the stored image renders
                            // blurred + veiled behind the glass,
                            // so a sharp preview here promised a
                            // backdrop the home never shows.
                            // Quarter radius: the preview is far
                            // smaller than the full-screen backdrop.
                            .scaleEffect(1.10 + customBackgroundBlur / 160)
                            .blur(radius: CGFloat(customBackgroundBlur) / 4)
                            // Mirror the backdrop's dark
                            // gradient (white ink sits on it),
                            // not the old white veil.
                            .overlay(LinearGradient(
                                colors: [Color.black.opacity(0.22),
                                         Color.black.opacity(0.06),
                                         Color.black.opacity(0.24)],
                                startPoint: .top, endPoint: .bottom))
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                            .accessibilityLabel("当前背景图片预览")
                    }
                    if customBackgroundRevision > 0 {
                        Button("删除背景图片", role: .destructive) {
                            SeamBackgroundStore.remove()
                            customBackgroundRevision = 0
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("背景磨砂程度")
                            Spacer()
                            Text("\(Int(customBackgroundBlur))")
                                .foregroundStyle(SeamStyle.secondaryInk)
                                .monospacedDigit()
                        }
                        Slider(value: $customBackgroundBlur, in: 0...40, step: 1)
                            .tint(SeamStyle.pink)
                        Text("选一张图当背景，磨砂后从液态玻璃卡片里透出来。0 是原图，越大越糊。")
                            .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                } header: {
                    Label("自定义背景", systemImage: "photo.on.rectangle.angled")
                        .font(.seam(13))
                        .foregroundStyle(SeamStyle.secondaryInk)
                }
                .listRowBackground(SeamStyle.rowBackground)
                Section {
#if SEAMLY_PLUGIN
                    LabeledContent("当前版本", value: "2.3 插件版")
#else
                    LabeledContent("当前版本", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
#endif
                }
                .listRowBackground(SeamStyle.rowBackground)
            }
            .font(.seam(15))
            .foregroundStyle(SeamStyle.ink)
            .task(id: customBackgroundRevision) {
                settingsBackgroundImage = customBackgroundRevision > 0
                    ? SeamBackgroundStore.load() : nil
            }
            .scrollContentBackground(.hidden)
            .background { SeamBackdrop() }
            .navigationTitle("拼图设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func resultPanel(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("拼接完成").font(.seam(20))
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .leading, endPoint: .trailing))
                Spacer()
                Text(resultSize).font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassEffect(.clear, in: .capsule)
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                       startPoint: .leading, endPoint: .trailing),
                        lineWidth: 1))
            }
            ZStack(alignment: .topTrailing) {
                ScrollView(.vertical) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity)
                }
                // Height follows the result's aspect (approx. card
                // width 340): a short two-shot result no longer sits
                // in a fixed 540pt well of empty glass, and a long
                // result still caps at 540 and scrolls.
                .frame(height: min(540, max(240,
                    340 * image.size.height / max(image.size.width, 1))))
                .background(Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.45),
                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                Button { previewRoute = SeamPreviewRoute(content: .seamed(image, resultURL, seamDetail)) } label: {
                    Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.seam(13))
                        .foregroundStyle(SeamStyle.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassEffect(.clear.interactive(), in: Capsule())
                        .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("全屏预览拼接长图")
            }
            if let resultURL {
                HStack(spacing: 10) {
                    ShareLink(item: resultURL) {
                        GlassActionLabel(title: "分享", icon: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                    Button { Task { await saveToPhotos(resultURL) } } label: {
                        GlassActionLabel(title: isSavingToPhotos ? "保存中…" : "保存到照片",
                                         icon: "arrow.down.to.line", loading: isSavingToPhotos)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSavingToPhotos)
                }
            }
        }
        .padding(18)
        .seamCard(radius: 28)
    }


    private var seamAdjustPanel: some View {
        // Lazy: a long recording carries up to 79 seam sliders,
        // and a plain VStack built every slider (glass, gradient
        // capsules and all) the moment the panel opened, even
        // though only a few fit on screen.
        LazyVStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                 Color(red: 0.62, green: 0.50, blue: 0.98)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                Text("接缝调整 · \(seamShifts.count) 条")
                    .font(.seam(15)).foregroundStyle(SeamStyle.ink)
                Spacer()
                if seamShifts != seamOriginalShifts {
                    Text("已调整 \(zip(seamShifts, seamOriginalShifts).filter { Int($0.rounded()) != Int($1.rounded()) }.count) 条")
                        .font(.seam(12))
                        .foregroundStyle(LinearGradient(
                            colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                     Color(red: 0.58, green: 0.42, blue: 0.96)],
                            startPoint: .leading, endPoint: .trailing))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .glassEffect(.clear, in: .capsule)
                        .overlay(Capsule().strokeBorder(
                            LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                    Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                           startPoint: .leading, endPoint: .trailing),
                            lineWidth: 1))
                }
            }
            ForEach(seamShifts.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(seamShifts.count > 1 ? "接缝 \(index + 1) 位移" : "接缝位移")
                            .font(.seam(17)).foregroundStyle(SeamStyle.ink)
                        Spacer()
                        if index < seamOriginalShifts.count,
                           Int(seamShifts[index].rounded()) != Int(seamOriginalShifts[index].rounded()) {
                            let delta = Int(seamShifts[index].rounded())
                                - Int(seamOriginalShifts[index].rounded())
                            Text(delta > 0 ? "+\(delta)" : "\(delta)")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(LinearGradient(
                                    colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                             Color(red: 0.58, green: 0.42, blue: 0.96)],
                                    startPoint: .leading, endPoint: .trailing))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .glassEffect(.clear, in: .capsule)
                                .overlay(Capsule().strokeBorder(
                                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.45),
                                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                                                   startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1))
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                        Text("\(Int(seamShifts[index].rounded()))")
                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .foregroundStyle(LinearGradient(
                                colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                         Color(red: 0.58, green: 0.42, blue: 0.96)],
                                startPoint: .leading, endPoint: .trailing))
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .glassEffect(.clear, in: .capsule)
                            .overlay(Capsule().strokeBorder(
                                LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                        Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                               startPoint: .leading, endPoint: .trailing),
                                lineWidth: 1))
                    }
                    HStack(spacing: 10) {
                        Button { adjustSeam(index, by: -10) } label: {
                            Image(systemName: "minus.circle.fill").font(.system(size: 38)).frame(width: 52, height: 52).contentShape(Rectangle())
                        }
                        .accessibilityLabel("接缝位移减少")
                        Slider(value: seamBinding(index), in: seamRange(index), step: 1)
                            // 粉紫, not system blue: the seam panel
                            // was the last blue control on a pink/
                            // lavender glass home.
                            .tint(SeamStyle.pink)
                            .scaleEffect(x: 1, y: 1.6)
                            .frame(height: 52)
                        Button { adjustSeam(index, by: 10) } label: {
                            Image(systemName: "plus.circle.fill").font(.system(size: 38)).frame(width: 52, height: 52).contentShape(Rectangle())
                        }
                        .accessibilityLabel("接缝位移增加")
                    }
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .leading, endPoint: .trailing))
                    .buttonStyle(.plain)
                }
            }
            Text("拖动滑杆或点加减微调，预览实时更新，保存与分享使用调整后的结果。")
                .font(.seam(14)).foregroundStyle(SeamStyle.secondaryInk)
            // No way back once a slider moved: restoring the
            // automatic shifts meant re-stitching from scratch.
            if seamShifts != seamOriginalShifts {
                Button {
                    seamShifts = seamOriginalShifts
                    scheduleSeamRender()
                } label: {
                    GlassActionLabel(title: "恢复自动位移", icon: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: seamShifts == seamOriginalShifts)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .seamCard(radius: 18)
        // Sliders/buttons stay live under the progress overlay's
        // edges while a stitch runs; adjusting then raced the
        // fresh result (see scheduleSeamRender). Dim + disable.
        .disabled(isWorking)
        .opacity(isWorking ? 0.55 : 1)
    }


    private var shortcutHelpPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("一键自动拼接").font(.seam(17)).foregroundStyle(SeamStyle.ink)
            Text("Seal / 原生安装").font(.seam(15)).foregroundStyle(SeamStyle.ink)
            Text("Seal 签名是原生安装，快捷指令里直接搜「拼接最近截图」动作加上，后台拼、只弹横幅、不打开软件。不要用打开网址的方式，那会把软件拉到前台。")
                .font(.seam(14)).foregroundStyle(SeamStyle.secondaryInk)
            Text("seamly://auto-stitch")
                .font(.system(size: 13).monospaced())
                .foregroundStyle(SeamStyle.secondaryInk)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .seamCard(radius: 12)
            Button {
                UIPasteboard.general.string = "seamly://auto-stitch"
                copiedSealURL = true
                copiedShortcutURL = false
            } label: {
                GlassActionLabel(title: copiedSealURL ? "已复制 Seal 地址" : "复制 Seal / 原生地址", icon: "doc.on.doc")
            }
            .buttonStyle(.plain)
            Text("Gnoix 容器").font(.seam(15)).foregroundStyle(SeamStyle.ink)
            Text("gnoix://livecontainer-launch?bundle-id=com.seamly.yeye&open-url=c2VhbWx5Oi8vYXV0by1zdGl0Y2g=")
                .font(.system(size: 13).monospaced())
                .foregroundStyle(SeamStyle.secondaryInk)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .seamCard(radius: 12)
            Button {
                UIPasteboard.general.string = "gnoix://livecontainer-launch?bundle-id=com.seamly.yeye&open-url=c2VhbWx5Oi8vYXV0by1zdGl0Y2g="
                copiedShortcutURL = true
                copiedSealURL = false
            } label: {
                GlassActionLabel(title: copiedShortcutURL ? "已复制 Gnoix 地址" : "复制 Gnoix 容器地址", icon: "doc.on.doc")
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 8) {
                Text("1. 打开「快捷指令」，新建快捷指令").font(.seam(15))
                Text("2. Seal / 原生：搜索「拼接最近截图」，添加这个动作（不要加 URL、不要加打开 URL）").font(.seam(15))
                Text("3. Gnoix 容器才用地址：添加「URL」粘贴第二个地址，再添加「打开 URL」").font(.seam(15))
                Text("4. 把这个快捷指令绑到控制中心，点一下自动拼接最近截图").font(.seam(15))
            }
            .foregroundStyle(SeamStyle.secondaryInk)
            Button {
                if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
            } label: {
                GlassActionLabel(title: "打开快捷指令 App", icon: "arrow.up.forward.app")
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .seamCard(radius: 18)
    }

    private func seamRange(_ index: Int) -> ClosedRange<Double> {
        let height = Double(sourceImages.first?.height ?? 0)
        // A fresh stitch can replace seamShifts with a shorter
        // list while the panel (and its slider bindings) is on
        // screen; unguarded indexing then crashed on the stale
        // index instead of just ignoring the stale control.
        guard seamShifts.indices.contains(index) else { return 0...1 }
        let base = index < seamOriginalShifts.count ? seamOriginalShifts[index] : seamShifts[index]
        return max(0, base - 800)...max(1, min(height, base + 800))
    }

    private func seamBinding(_ index: Int) -> Binding<Double> {
        Binding(get: { seamShifts.indices.contains(index) ? seamShifts[index] : 0 },
                set: { value in
                    guard seamShifts.indices.contains(index) else { return }
                    seamShifts[index] = value
                    scheduleSeamRender()
                })
    }

    private func adjustSeam(_ index: Int, by delta: Double) {
        guard seamShifts.indices.contains(index) else { return }
        let range = seamRange(index)
        seamShifts[index] = min(range.upperBound, max(range.lowerBound, seamShifts[index] + delta))
        scheduleSeamRender()
    }

    private func scheduleSeamRender() {
        // Dragging a seam slider while a fresh stitch is running
        // scheduled a render of the *previous* result's sources;
        // createSeam only bumps the generation when it starts, so
        // that render could land after the fresh stitch and
        // overwrite its result (image, file and size) with the
        // old adjusted one. The panel is disabled while working
        // too; this guard covers the binding path regardless.
        guard !isWorking else { return }
        seamAdjustTask?.cancel()
        // A render started for the previous result must not land
        // after a fresh stitch and overwrite it (cancel alone is
        // not enough once the detached render is already running).
        seamRenderGeneration += 1
        let generation = seamRenderGeneration
        let images = sourceImages
        let cachedSignatures = seamSignatures
        let cachedBars = seamBars
        let shifts = seamShifts.map { Int($0.rounded()) }
        let format = outputType == "JPG" ? "JPG" : "PNG"
        seamAdjustTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, images.count >= 2 else { return }
            let rendered: SeamResult
            do {
                rendered = try await Task.detached(priority: .userInitiated) {
                    try SeamEngine.render(images, shifts: shifts,
                                          signatures: cachedSignatures,
                                          bars: cachedBars)
                }.value
            } catch {
                // Silent failure left the slider moving with no
                // preview change and no explanation.
                // Generation too: a stale render's error alerted
                // over a fresh stitch that had already succeeded.
                if !Task.isCancelled, generation == seamRenderGeneration { showError(error, retryable: false) }
                return
            }
            guard !Task.isCancelled, generation == seamRenderGeneration else { return }
            let uiImage = UIImage(cgImage: rendered.image)
            // Encode off the main actor: slider ticks re-encode the
            // whole long image and froze the slider mid-drag.
            let data = await Task.detached(priority: .userInitiated) {
                format == "JPG" ? uiImage.jpegData(compressionQuality: 1.0) : uiImage.pngData()
            }.value
            guard let data, !Task.isCancelled, generation == seamRenderGeneration else { return }
            // Overwrite the current result file: saving a fresh UUID
            // file per slider tick flooded history with near-identical
            // long images.
            let url: URL
            if let existing = resultURL,
               existing.pathExtension.lowercased() == format.lowercased(),
               (try? data.write(to: existing, options: .atomic)) != nil {
                url = existing
            } else if let existing = resultURL,
                      // Format changed after stitching: write beside
                      // the old file under the new extension and drop
                      // the old one. Saving a fresh UUID file here
                      // flooded history on every slider tick, since
                      // resultURL never matched the new format.
                      (try? data.write(to: existing.deletingPathExtension()
                          .appendingPathExtension(format.lowercased()),
                          options: .atomic)) != nil {
                url = existing.deletingPathExtension()
                    .appendingPathExtension(format.lowercased())
                try? FileManager.default.removeItem(at: existing)
            } else if let saved = try? SeamHistory.save(data, fileExtension: format.lowercased()) {
                url = saved
            } else { return }
            if rendered.signatures.count == images.count {
                seamSignatures = rendered.signatures
            }
            if rendered.bars.count == shifts.count {
                seamBars = rendered.bars
            }
            resultImage = uiImage
            resultURL = url
            // Keep the auto-break label: overwriting with the
            // used-segment count alone made a folded result read
            // as if every shot had stitched after one slider tick.
            resultSize = "\(rendered.image.width) × \(rendered.image.height) · \(resultCountLabel.isEmpty ? "\(images.count) 张" : resultCountLabel)"
            seamDetail = shifts.map(String.init).joined(separator: " ")
        }
    }

    private var progressOverlay: some View {
        ZStack {
            Color.black.opacity(0.14).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .semibold))
                    .symbolEffect(.pulse, options: .repeating)
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56)
                    .glassEffect(.clear, in: .circle)
                    .overlay(Circle().strokeBorder(
                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.65),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.65)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2))
                ProgressView(value: progress).frame(width: 180)
                    .tint(Color(red: 0.92, green: 0.36, blue: 0.62))
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(LinearGradient(
                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                        startPoint: .leading, endPoint: .trailing))
                Text(stage).font(.seam(15)).foregroundStyle(SeamStyle.ink)
                Text("正在本机处理截图").font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
            }
            .padding(.horizontal, 28).padding(.vertical, 24)
            .seamCard(radius: 24)
        }
        // Block touches while working: hit-testing off let taps
        // fall through to buttons/history under the overlay.
        .contentShape(Rectangle())
    }

    /// Open-auto-stitch: for launchers that can only open the app
    /// (e.g. Seal guest-app shortcut), stitch the newest batch as
    /// soon as the app opens / returns to foreground. Same batch
    /// (same asset identifiers) is never auto-stitched twice.
    private func refreshAndMaybeAutoStitch() async {
        // .task and the scenePhase handler both fire on launch /
        // foreground; without this guard two polls raced the same
        // recording session and one stitched a deleted directory.
        // A foreground return during a refresh (recording poll can
        // run ~28s) used to be dropped, leaving the stale batch on
        // screen until the next foreground. Queue one rerun.
        if isRefreshing { refreshPending = true; return }
        isRefreshing = true
        defer {
            isRefreshing = false
            if refreshPending {
                refreshPending = false
                Task { await refreshAndMaybeAutoStitch() }
            }
        }
#if !SEAMLY_PLUGIN
        // A finished screen recording waiting in the shared container is
        // stitched first, whether or not open-auto-stitch is enabled.
        if !isWorking {
            // Stop-recording can land a beat after we return to the
            // foreground; poll briefly instead of checking once and
            // silently giving up.
            for _ in 0..<14 {
                if let session = RecordingStitch.pendingSession() {
                    await stitchPendingRecording(session)
                    recordingStatus = recordingStatusText()
                    // Fall through to the batch refresh below:
                    // returning here left the screenshot batch stale
                    // (and open-auto-stitch skipped) for the whole
                    // foreground session after a recording stitch.
                    break
                }
                guard RecordingStitch.hasFreshUnfinishedSession else { break }
                recordingStatus = recordingStatusText()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            recordingStatus = recordingStatusText()
        }
#endif
        await batch.refresh()
#if !SEAMLY_PLUGIN
        // Also when the recording poll above was skipped
        // (isWorking): the status line otherwise kept whatever
        // it said before the current job started.
        recordingStatus = recordingStatusText()
#endif
        guard autoStitchOnOpen, !isWorking, batch.assets.count >= 2 else { return }
        // Sorted: the same batch reordered with the move arrows
        // is still the same batch — an ordered signature read
        // the reorder as a new batch and auto-stitched (and
        // re-saved to Photos) on the next foreground return.
        let signature = batch.assets.map(\.localIdentifier)
            .sorted().joined(separator: "|")
        guard signature != lastAutoStitchedBatchSignature else { return }
        lastAutoStitchedBatchSignature = signature
        let previousResultURL = resultURL
        await stitchRecentBatch(presentPreview: false)
        guard let resultURL, resultURL != previousResultURL else {
            // Failed: allow a retry on next open/foreground.
            lastAutoStitchedBatchSignature = ""
            return
        }
        let savedNote = await saveToPhotosSilently(resultURL)
        await notifyAutoStitchDone(savedNote: savedNote)
    }

    /// Returns the banner wording, not just success/failure: a
    /// failed Photos write with permission already granted used
    /// to read "相册未授权" and sent the user to Settings for
    /// nothing (same fix as AutoSeamService).
    @discardableResult
    private func saveToPhotosSilently(_ url: URL) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "已存入拼接历史（相册未授权）"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
            return "已存入相册"
        } catch {
            return "已存入拼接历史（存相册失败）"
        }
    }

    private func notifyAutoStitchDone(savedNote: String) async {
#if !SEAMLY_PLUGIN
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        let content = UNMutableNotificationContent()
        content.title = "Seamly 拼接完成"
        content.body = "最近一批截图已自动拼接，长图 \(resultSize)，\(savedNote)。"
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString,
                                                    content: content, trigger: nil))
#endif
    }

    private func stitchRecentBatch(snapshot: [PHAsset]? = nil, presentPreview: Bool = true) async {
        // Previously a second call while working fell through and
        // ran a concurrent stitch, then cleared the first job's
        // isWorking flag on exit.
        guard !isWorking else { return }
        lastAction = .batch(snapshot ?? batch.assets)
        isWorking = true
        progress = 0.05
        stage = "读取最近截图…"
        defer { isWorking = false }
        do {
            let images = try await batch.originalImages(from: snapshot ?? batch.assets) { done, total in
                Task { @MainActor in
                    progress = 0.05 + 0.45 * Double(done) / Double(max(total, 1))
                    stage = "读取第 \(done) / \(total) 张…"
                }
            }
            try await createSeam(images, presentPreview: presentPreview)
        } catch { showError(error) }
        await runPendingManualStitch()
    }

    private func runPendingManualStitch() async {
        if pendingManualStitch, manualSelection.count >= 2 {
            pendingManualStitch = false
            isWorking = false
            await stitchManualSelection()
            return
        }
        pendingManualStitch = false
#if !SEAMLY_PLUGIN
        // A recording that finished while a manual/batch stitch was
        // running was skipped by the foreground check (isWorking)
        // and then sat pending until the next foreground. Pick it
        // up as soon as the current job ends.
        if let session = RecordingStitch.pendingSession() {
            isWorking = false
            await stitchPendingRecording(session)
            recordingStatus = recordingStatusText()
        }
#endif
    }

    private func stitchManualSelection(items: [PhotosPickerItem]? = nil) async {
        let items = items ?? manualSelection
        guard !isWorking, items.count >= 2 else { return }
        lastAction = .manual(items)
        isWorking = true
        progress = 0.05
        stage = "读取所选截图…"
        defer { isWorking = false }
        do {
            var images: [CGImage] = []
            for (index, item) in items.enumerated() {
                stage = "读取第 \(index + 1) / \(items.count) 张…"
                progress = 0.05 + 0.45 * Double(index + 1) / Double(items.count)
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = ScreenshotBatchStore.uprightImage(from: data) else {
                    throw SeamInputError.unreadableImage
                }
                images.append(image)
            }
            try await createSeam(images)
        } catch { showError(error) }
        await runPendingManualStitch()
    }

    private func createSeam(_ images: [CGImage], keepFirstIfBroken: Bool = true, recording: Bool = false, presentPreview: Bool = true) async throws {
        stage = "识别重叠并拼接…"
        progress = 0.65
        // Align-off is a screenshot preference; recording frames
        // stacked whole would repeat every screen and blow the
        // output limit, so recording always aligns.
        let align = recording || alignAutomatically
        seamRenderGeneration += 1
        seamAdjustTask?.cancel()
        let seamed = try await Task.detached(priority: .userInitiated) {
            try SeamEngine.combine(images, align: align, keepFirstIfBroken: keepFirstIfBroken, recording: recording)
        }.value
        stage = "保存长图…"
        progress = 0.9
        let uiImage = UIImage(cgImage: seamed.image)
        // Normalize like AutoSeamService: a stray stored value must
        // not save PNG bytes under a non-png extension.
        let format = outputType == "JPG" ? "JPG" : "PNG"
        // PNG-encoding a full long image on the main actor froze
        // the progress overlay (and every tap) for seconds.
        let url = try await Task.detached(priority: .userInitiated) {
            guard let data = format == "JPG" ? uiImage.jpegData(compressionQuality: 1.0) : uiImage.pngData() else {
                throw SeamInputError.renderFailed
            }
            return try SeamHistory.save(data, fileExtension: format.lowercased())
        }.value
        sourceImages = Array(images[seamed.usedRange])
        seamShifts = seamed.shifts.map(Double.init)
        seamOriginalShifts = seamShifts
        seamSignatures = seamed.signatures
        seamBars = seamed.bars
        resultImage = uiImage
        resultURL = url
        resultCountLabel = seamed.usedCount < images.count
            ? "已自动折断，拼连续段 \(seamed.usedCount) / \(images.count) 张"
            : "\(images.count) 张"
        resultSize = "\(seamed.image.width) × \(seamed.image.height) · \(resultCountLabel)"
        seamDetail = seamed.shifts.map(String.init).joined(separator: " ")
        showSeamDetail = false
        progress = 1
        // Open-auto-stitch must stay banner-only; popping the
        // fullscreen preview on every foreground return hijacked
        // whatever the user opened the app to do.
        if presentPreview {
            previewRoute = SeamPreviewRoute(content: .seamed(uiImage, url, seamDetail))
        }
    }

    /// Retry in the alert re-runs the last batch/manual stitch, so
    /// errors from other paths (recording stitch, seam-adjust
    /// render) must clear it: they showed a 重试 button that
    /// re-stitched an unrelated batch instead of retrying what
    /// actually failed.
    private func showError(_ error: Error, retryable: Bool = true) {
        if !retryable { lastAction = nil }
        alertTitle = "拼接遇到问题"
        alertText = error.localizedDescription
    }

    private func saveToPhotos(_ url: URL) async {
        // Rapid taps queued one Photos save per tap (the auth
        // prompt / performChanges await left the button live),
        // filling the library with identical long images.
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            alertTitle = "无法保存"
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

private struct GlassActionLabel: View {
    let title: String
    let icon: String
    var loading = false

    var body: some View {
        HStack(spacing: 8) {
            if loading { ProgressView() }
            else { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
            Text(title).font(.seam(16))
        }
        .foregroundStyle(SeamStyle.ink)
        .seamReadableShadow()
        .frame(maxWidth: .infinity, minHeight: 50)
        .glassEffect(.clear.interactive(), in: .capsule)
        .contentShape(Capsule())
        // Same 粉紫 gradient rim as the tiles/floating button;
        // plain white read flat next to them.
        .overlay(Capsule().strokeBorder(
            LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                    Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                           startPoint: .leading, endPoint: .trailing),
            lineWidth: 1))
    }
}

private struct DashboardTile: View {
    let icon: String
    let title: String
    let subtitle: String
    /// Expandable tiles （接缝调整/快捷指令） point the chevron down
    /// while their panel is open instead of always implying a push.
    var expanded = false

    var body: some View {
        VStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LinearGradient(
                    colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                             Color(red: 0.58, green: 0.42, blue: 0.96)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 38, height: 38)
                .glassEffect(.clear.interactive(), in: .circle)
                .overlay(Circle().strokeBorder(
                    LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                            Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
            VStack(alignment: .center, spacing: 3) {
                Text(title).font(.seam(16)).foregroundStyle(SeamStyle.ink)
                    .seamReadableShadow()
                    .multilineTextAlignment(.center)
                Text(subtitle).font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                    .seamReadableShadow()
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .center)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "chevron.right")
                .font(.seam(11))
                .foregroundStyle(SeamStyle.tertiaryInk)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .animation(.easeInOut(duration: 0.25), value: expanded)
                .padding(12)
                .allowsHitTesting(false)
        }
        .padding(15)
        .seamCard(radius: 22, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}
