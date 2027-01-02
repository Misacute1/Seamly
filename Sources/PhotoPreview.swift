import Photos
import SwiftUI
import UIKit

struct SeamPreviewRoute: Identifiable {
    enum Content {
        case screenshots([PHAsset], Int, [String: UIImage])
        case seamed(UIImage, URL?, String)
    }
    let content: Content
    let id = UUID()
}

/// build21 batch preview restored: swipe between screenshots, thumbnail first,
/// original loaded only for the visible page, paging locked while zoomed.
struct ScreenshotPreviewView: View {
    let assets: [PHAsset]
    let thumbnails: [String: UIImage]
    let onClose: () -> Void
    @State private var index: Int
    @State private var zoomed = false

    init(assets: [PHAsset], initialIndex: Int, thumbnails: [String: UIImage], onClose: @escaping () -> Void) {
        self.assets = assets
        self.thumbnails = thumbnails
        self.onClose = onClose
        _index = State(initialValue: initialIndex)
    }

    @State private var chromeVisible = true

    var body: some View {
        // No GeometryReader/fixed frame: that pinned the preview to the
        // safe-area rect, so ignoresSafeArea could not expand the image
        // edge-to-edge and black bands showed top/bottom on device.
        // True fullscreen: paging ScrollView, not TabView. On iOS 26 the
        // page-style TabView insets each page as a rounded card with black
        // bands around it, which is exactly the not-fullscreen look seen
        // on device. ScrollView paging pages are exactly container-sized
        // and bleed to every screen edge.
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(assets.indices, id: \.self) { page in
                    ScreenshotPage(asset: assets[page],
                                   thumbnail: thumbnails[assets[page].localIdentifier],
                                   active: page == index,
                                   onSingleTap: toggleChrome) { isZoomed in
                        if page == index { zoomed = isZoomed }
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding(get: { index }, set: { if let v = $0 { index = v } }))
        .scrollIndicators(.hidden)
        .scrollDisabled(zoomed)
        .onChange(of: index) { _, _ in zoomed = false }
        .background(Color.black)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.all)
            .overlay(alignment: .top) {
                if chromeVisible {
                    HStack(alignment: .center) {
                        LiquidPreviewCapsule {
                            Text("截图 \(index + 1) / \(assets.count)")
                                .font(.seam(15))
                                .foregroundStyle(.black.opacity(0.88))
                                .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
                        }
                        Spacer(minLength: 12)
                        LiquidPreviewCloseButton(action: onClose)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    // Chrome stays inside the app bounds (no ignoresSafeArea
                    // on the overlay): in LiveContainer the host clips the
                    // app to a narrower rect, so expanding chrome to the
                    // device width got both ends cut off. 64pt top sits
                    // below the Dynamic Island band, fully visible.
                    .padding(.top, 64)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .overlay(alignment: .bottom) {
                if chromeVisible && assets.count > 1 {
                    LiquidPreviewDots(count: assets.count, index: index)
                        // Raised clear of the screenshot's own bottom bar.
                        .padding(.bottom, 104)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        .statusBarHidden(true)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .presentationBackground(Color.black)
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.22)) { chromeVisible.toggle() }
    }
}

private struct ScreenshotPage: View {
    let asset: PHAsset
    let thumbnail: UIImage?
    let active: Bool
    var onSingleTap: (() -> Void)? = nil
    let onZoomChanged: (Bool) -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let displayed = image ?? thumbnail {
                PhotoScrollView(image: displayed, fillScreen: true, onZoomChanged: onZoomChanged, onSingleTap: onSingleTap)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.all)
                if failed, image == nil {
                    // Original failed but a thumbnail is showing:
                    // the retry UI below was unreachable, so the
                    // page stayed low-res with no way to retry.
                    VStack {
                        Spacer()
                        Button("原图读取失败，点此重试") { retry += 1 }
                            .font(.seam(14))
                            .foregroundStyle(.black.opacity(0.88))
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .glassEffect(.clear.interactive(), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.65), lineWidth: 1))
                            .buttonStyle(.plain)
                            .padding(.bottom, 140)
                    }
                }
            } else if failed {
                // No retry meant swiping away and back was the only
                // way to re-read a transient Photos failure.
                VStack(spacing: 16) {
                    ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(.white)
                    Button("重试") { retry += 1 }
                        .font(.seam(15))
                        .foregroundStyle(.black.opacity(0.88))
                        .padding(.horizontal, 22).padding(.vertical, 11)
                        .glassEffect(.clear.interactive(), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.65), lineWidth: 1))
                        .buttonStyle(.plain)
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        // Asset id in the task key: a page reused for a different
        // asset while staying active kept showing the previous
        // screenshot's original.
        .task(id: "\(asset.localIdentifier)-\(active)-\(retry)") {
            guard active else { image = nil; failed = false; return }
            failed = false
            image = nil
            do {
                let original = try await ScreenshotBatchStore.originalImage(for: asset)
                guard !Task.isCancelled else { return }
                image = UIImage(cgImage: original)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}


/// Fully rebuilt one-tap result preview: immersive long-image page with
/// clear liquid-glass chrome and a bottom action toolbar. Manual stitching
/// reuses the same page; the home result card opens it too.
struct SeamResultPreviewView: View {
    let image: UIImage
    let fileURL: URL?
    let seamDetail: String
    let onClose: () -> Void
    @State private var chromeVisible = true
    @State private var showSeams = false
    @State private var alertText: String?
    @State private var isSavingToPhotos = false

    var body: some View {
        // Edge-to-edge: no GeometryReader/fixed safe-area frame (see
        // ScreenshotPreviewView), image fills the whole screen and the
        // clear-glass chrome floats over it.
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoScrollView(image: image, onSingleTap: toggleChrome)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(.all)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.all)
            .overlay(alignment: .top) {
                if chromeVisible {
                    HStack(alignment: .center) {
                        LiquidPreviewCapsule {
                            Text("拼接结果")
                                .font(.seam(15))
                                .foregroundStyle(.black.opacity(0.88))
                                .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
                        }
                        Spacer(minLength: 12)
                        LiquidPreviewCloseButton(action: onClose)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 64)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .overlay(alignment: .bottom) {
                if chromeVisible {
                    VStack(spacing: 10) {
                        if showSeams {
                            LiquidPreviewCapsule {
                                // A long recording carries up to 79
                                // seam values; uncapped, the capsule
                                // grew over most of the preview.
                                // Cap it and scroll inside instead.
                                ScrollView(.vertical) {
                                    Text(seamDetail.isEmpty ? "无接缝数据" : "接缝位移 \(seamDetail)")
                                        .font(.seam(13))
                                        .foregroundStyle(.black.opacity(0.88))
                                        .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxHeight: 132)
                                .scrollIndicators(.hidden)
                            }
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        HStack(spacing: 10) {
                            if let fileURL {
                                ShareLink(item: fileURL) {
                                    ResultToolbarLabel(title: "分享", icon: "square.and.arrow.up")
                                }
                                .buttonStyle(.plain)
                                Button { Task { await saveToPhotos(fileURL) } } label: {
                                    ResultToolbarLabel(title: isSavingToPhotos ? "保存中…" : "保存到照片",
                                                       icon: "arrow.down.to.line", loading: isSavingToPhotos)
                                }
                                .buttonStyle(.plain)
                                .disabled(isSavingToPhotos)
                            }
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) { showSeams.toggle() }
                            } label: {
                                ResultToolbarLabel(title: "接缝", icon: "rectangle.split.2x1")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 34)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        .statusBarHidden(true)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .presentationBackground(Color.black)
        .alert("提示", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
            Button("好", role: .cancel) { alertText = nil }
        } message: { Text(alertText ?? "") }
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.22)) { chromeVisible.toggle() }
    }

    private func saveToPhotos(_ url: URL) async {
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            alertText = "没有照片图库的添加权限，请在系统设置中允许保存。"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
            alertText = "长图已保存到系统照片图库。"
        } catch {
            alertText = error.localizedDescription
        }
    }
}

/// Clear liquid-glass toolbar label shared by the result preview and the
/// history detail bottom bar (no dark/black capsule background).
struct ResultToolbarLabel: View {
    let title: String
    let icon: String
    var loading = false
    var body: some View {
        HStack(spacing: 7) {
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
            }
            // Three capsules （分享/保存到照片/删除） at fixed size
            // overflowed narrow screens; let the text shrink a
            // touch instead of pushing a capsule off-edge.
            Text(title).font(.seam(15)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(.black.opacity(0.88))
        .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .glassEffect(.clear.interactive(), in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.95),
                                                Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
        .contentShape(Capsule())
    }
}

struct ZoomablePhotoPreview: View {
    let image: UIImage?
    let title: String
    var failed = false
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Binding var chromeVisible: Bool

    var body: some View {
        // Edge-to-edge: no GeometryReader/fixed safe-area frame (see
        // ScreenshotPreviewView), image fills the whole screen and the
        // clear-glass chrome floats over it.
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                PhotoScrollView(image: image, onSingleTap: toggleChrome)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.all)
            } else if failed {
                ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.all)
            .overlay(alignment: .top) {
                if chromeVisible {
                    HStack(alignment: .center) {
                        LiquidPreviewCapsule {
                            Text(title)
                                .font(.seam(15))
                                .foregroundStyle(.black.opacity(0.88))
                                .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
                        }
                        Spacer(minLength: 12)
                        LiquidPreviewCloseButton {
                            if let onClose { onClose() } else { dismiss() }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 64)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        .statusBarHidden(true)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .presentationBackground(Color.black)
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.22)) { chromeVisible.toggle() }
    }
}

// MARK: - Immersive liquid-glass preview chrome

/// Liquid-glass capsule for the screenshot order / title card. A light dark
/// tint keeps white text readable over pale screenshots while the regular
/// glass material, bright rim and soft shadow give it real presence.
private struct LiquidPreviewCapsule<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            // No fixedSize: a long seam-shift list overflowed both
            // screen edges instead of wrapping inside the capsule.
            .glassEffect(.clear.interactive(), in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.95),
                                                Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }

    }
}

private struct LiquidPreviewCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.seam(16))
                .foregroundStyle(.black.opacity(0.88))
                .shadow(color: .white.opacity(0.55), radius: 2, y: 1)
                .frame(width: 48, height: 48)
                .glassEffect(.clear.interactive(), in: Circle())
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.95),
                                                Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
                }

                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭预览")
    }
}

private struct LiquidPreviewDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { page in
                Capsule()
                     .fill(page == index
                          ? AnyShapeStyle(LinearGradient(
                                colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                         Color(red: 0.58, green: 0.42, blue: 0.96)],
                                startPoint: .leading, endPoint: .trailing))
                          : AnyShapeStyle(Color.black.opacity(0.32)))
                    .frame(width: page == index ? 18 : 7, height: 7)
                    .shadow(color: .white.opacity(0.5), radius: 1, y: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.clear, in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.95),
                                                Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }

        .animation(.easeInOut(duration: 0.2), value: index)
        .accessibilityLabel("第 \(index + 1) 张，共 \(count) 张")
    }
}

private final class PhotoViewport: UIScrollView {
    var fillScreen = false
    let photo = UIImageView()
    var displayedImage: UIImage?
    private var fittedBounds: CGSize = .zero
    /// Zoom/position captured when the image is swapped for a
    /// same-aspect one (thumbnail -> original in the screenshot
    /// preview): refitting from scratch dropped the user's zoom
    /// and reading spot the moment the original landed.
    private var pendingRestore: (zoom: CGFloat, fractionX: CGFloat, fractionY: CGFloat)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumZoomScale = 1
        maximumZoomScale = 5
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = true
        backgroundColor = .black
        photo.contentMode = .scaleToFill
        photo.isUserInteractionEnabled = true
        addSubview(photo)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Force the next layout to refit even if bounds are
    /// unchanged (fillScreen toggled under the same image:
    /// fittedBounds still matched, so layoutSubviews returned
    /// early and the photo kept the old fill/fit frame).
    func invalidateFit() {
        fittedBounds = .zero
        setNeedsLayout()
    }

    func setImage(_ image: UIImage) {
        guard displayedImage !== image else { return }
        if let old = displayedImage, fittedBounds != .zero,
           contentSize.width > 0, contentSize.height > 0,
           old.size.width > 0, old.size.height > 0,
           image.size.width > 0, image.size.height > 0 {
            let oldAspect = old.size.width / old.size.height
            let newAspect = image.size.width / image.size.height
            // Same picture at a different resolution (thumbnail
            // 360x780 vs original 1320x2868 aspects differ ~0.3%
            // from rounding): keep zoom and position. A genuinely
            // different image still starts fresh.
            if abs(oldAspect - newAspect) / oldAspect < 0.02 {
                pendingRestore = (
                    zoom: zoomScale,
                    fractionX: (contentOffset.x + contentInset.left) / contentSize.width,
                    fractionY: (contentOffset.y + contentInset.top) / contentSize.height)
            }
        }
        displayedImage = image
        photo.image = image
        fittedBounds = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fittedBounds, bounds.width > 0, bounds.height > 0,
              let image = displayedImage, image.size.width > 0, image.size.height > 0 else { return }
        // Bounds changes (rotation, split view) used to reset zoom
        // and jump back to the top of the long image, losing the
        // reading position. Preserve both proportionally.
        let restore = pendingRestore
        pendingRestore = nil
        let hadFitted = (fittedBounds != .zero && contentSize.height > 0)
            || restore != nil
        let oldZoom = restore?.zoom ?? zoomScale
        let oldFraction = restore?.fractionY ?? (hadFitted
            ? (contentOffset.y + contentInset.top) / max(contentSize.height, 1) : 0)
        let oldFractionX = restore?.fractionX ?? (hadFitted
            ? (contentOffset.x + contentInset.left) / max(contentSize.width, 1) : 0)
        fittedBounds = bounds.size
        setZoomScale(1, animated: false)
        contentInset = .zero
        if fillScreen {
            // True fullscreen fill of the app bounds: scale to cover both
            // axes (slight crop on the long axis), never black bands.
            let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
            photo.frame = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        } else {
            let height = bounds.width * image.size.height / image.size.width
            photo.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        }
        contentSize = photo.frame.size
        centerPhoto()
        if fillScreen && !hadFitted {
            // Centre the fill crop so both cropped edges share the overflow.
            contentOffset = CGPoint(x: max(-contentInset.left, (contentSize.width - bounds.width) / 2),
                                    y: max(-contentInset.top, (contentSize.height - bounds.height) / 2))
        } else if hadFitted {
            // Fill-screen pages used to re-centre and drop zoom on
            // every bounds change (rotation), losing the spot the
            // user was reading; preserve like the long-image path.
            if oldZoom > 1.001 { setZoomScale(oldZoom, animated: false) }
            // contentSize is already the zoomed size here:
            // UIScrollView scales it automatically with
            // zoomScale (same fact centerPhoto relies on).
            // Multiplying by zoomScale again double-counted
            // the zoom, so a zoomed preview restored at the
            // very bottom (fraction 0.5 at zoom 2 landed at
            // fraction 1.0) instead of the reading spot, on
            // rotation and on thumbnail->original swaps alike.
            let maxY = max(-contentInset.top,
                           contentSize.height - bounds.height + contentInset.bottom)
            let maxX = max(-contentInset.left,
                           contentSize.width - bounds.width + contentInset.right)
            contentOffset = CGPoint(
                x: fillScreen
                    ? min(maxX, max(-contentInset.left,
                                    oldFractionX * contentSize.width - contentInset.left))
                    : -contentInset.left,
                y: min(maxY, max(-contentInset.top,
                                  oldFraction * contentSize.height - contentInset.top)))
        } else {
            // Long image: start at the very top, scroll down to read.
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer && zoomScale <= 1.001 {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.x) > abs(velocity.y) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func centerPhoto() {
        // contentSize is already the zoomed size: UIScrollView
        // scales it automatically with zoomScale. Multiplying by
        // zoomScale again double-counted the zoom, so a short
        // image zoomed 1.5x (446pt tall in an 852pt viewport)
        // got inset 0 and pinned to the top instead of the
        // centred 91.5pt.
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

private struct PhotoScrollView: UIViewRepresentable {
    let image: UIImage
    var fillScreen = false
    var onZoomChanged: ((Bool) -> Void)? = nil
    var onSingleTap: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onZoomChanged: onZoomChanged, onSingleTap: onSingleTap) }

    func makeUIView(context: Context) -> PhotoViewport {
        let view = PhotoViewport(frame: .zero)
        view.delegate = context.coordinator
        view.fillScreen = fillScreen
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        // Single tap toggles the immersive chrome; it must wait for the
        // double-tap zoom to fail so the two gestures never fight.
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        view.addGestureRecognizer(singleTap)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: PhotoViewport, context: Context) {
        context.coordinator.onZoomChanged = onZoomChanged
        context.coordinator.onSingleTap = onSingleTap
        if uiView.fillScreen != fillScreen {
            uiView.fillScreen = fillScreen
            uiView.displayedImage = nil
            uiView.invalidateFit()
        }
        uiView.setImage(image)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onZoomChanged: ((Bool) -> Void)?
        var onSingleTap: (() -> Void)?
        init(onZoomChanged: ((Bool) -> Void)?, onSingleTap: (() -> Void)?) {
            self.onZoomChanged = onZoomChanged
            self.onSingleTap = onSingleTap
        }

        @objc func singleTap(_ gesture: UITapGestureRecognizer) {
            onSingleTap?()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? PhotoViewport)?.photo
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PhotoViewport)?.centerPhoto()
            onZoomChanged?(scrollView.zoomScale > 1.001)
        }

        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? PhotoViewport else { return }
            if view.zoomScale > 1 {
                view.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: view.photo)
                let size = CGSize(width: view.bounds.width / 2, height: view.bounds.height / 2)
                view.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                     width: size.width, height: size.height), animated: true)
            }
        }
    }
}
