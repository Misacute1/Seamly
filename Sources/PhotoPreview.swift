import Photos
import SwiftUI
import UIKit

struct StitchPreviewRoute: Identifiable {
    enum Content {
        case screenshots([PHAsset], Int, [String: UIImage])
        case stitched(UIImage)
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
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                TabView(selection: $index) {
                    ForEach(assets.indices, id: \.self) { page in
                        ScreenshotPage(asset: assets[page],
                                       thumbnail: thumbnails[assets[page].localIdentifier],
                                       active: page == index,
                                       onSingleTap: toggleChrome) { isZoomed in
                            if page == index { zoomed = isZoomed }
                        }
                        .tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .scrollDisabled(zoomed)
                .onChange(of: index) { _, _ in zoomed = false }
                .ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                if chromeVisible {
                    HStack(alignment: .center) {
                        LiquidPreviewCapsule {
                            Text("截图 \(index + 1) / \(assets.count)")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        }
                        Spacer()
                        LiquidPreviewCloseButton(action: onClose)
                    }
                    .padding(.horizontal, 18)
                    // Sit below the Dynamic Island / status-bar band so the
                    // floating chrome never covers the screenshot's own
                    // time or battery glyphs.
                    .padding(.top, max(proxy.safeAreaInsets.top, 54) + 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .overlay(alignment: .bottom) {
                if chromeVisible && assets.count > 1 {
                    LiquidPreviewDots(count: assets.count, index: index)
                        .padding(.bottom, max(proxy.safeAreaInsets.bottom, 20) + 16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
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

    var body: some View {
        ZStack {
            Color.black
            if let displayed = image ?? thumbnail {
                PhotoScrollView(image: displayed, onZoomChanged: onZoomChanged, onSingleTap: onSingleTap)
            } else if failed {
                ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: active) {
            guard active else { image = nil; failed = false; return }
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

struct ZoomablePhotoPreview: View {
    let image: UIImage?
    let title: String
    var failed = false
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var chromeVisible = true

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    PhotoScrollView(image: image, onSingleTap: toggleChrome)
                        .ignoresSafeArea()
                } else if failed {
                    ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white).controlSize(.large)
                }
            }
            .overlay(alignment: .top) {
                if chromeVisible {
                    HStack(alignment: .center) {
                        LiquidPreviewCapsule {
                            Text(title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        }
                        Spacer()
                        LiquidPreviewCloseButton {
                            if let onClose { onClose() } else { dismiss() }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, max(proxy.safeAreaInsets.top, 54) + 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .preferredColorScheme(.dark)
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
            .glassEffect(.regular.tint(.black.opacity(0.22)).interactive(), in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.18), .white.opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
    }
}

private struct LiquidPreviewCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .frame(width: 48, height: 48)
                .glassEffect(.regular.tint(.black.opacity(0.22)).interactive(), in: Circle())
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.2), .white.opacity(0.5)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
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
                    .fill(.white.opacity(page == index ? 0.95 : 0.38))
                    .frame(width: page == index ? 18 : 7, height: 7)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(.black.opacity(0.22)), in: Capsule())
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.15), .white.opacity(0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
        .animation(.easeInOut(duration: 0.2), value: index)
        .accessibilityLabel("第 \(index + 1) 张，共 \(count) 张")
    }
}

private final class PhotoViewport: UIScrollView {
    let photo = UIImageView()
    var displayedImage: UIImage?
    private var fittedBounds: CGSize = .zero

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

    func setImage(_ image: UIImage) {
        guard displayedImage !== image else { return }
        displayedImage = image
        photo.image = image
        fittedBounds = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fittedBounds, bounds.width > 0, bounds.height > 0,
              let image = displayedImage, image.size.width > 0, image.size.height > 0 else { return }
        fittedBounds = bounds.size
        setZoomScale(1, animated: false)
        contentInset = .zero
        let height = bounds.width * image.size.height / image.size.width
        photo.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        contentSize = photo.frame.size
        centerPhoto()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer && zoomScale <= 1.001 {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.x) > abs(velocity.y) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func centerPhoto() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

private struct PhotoScrollView: UIViewRepresentable {
    let image: UIImage
    var onZoomChanged: ((Bool) -> Void)? = nil
    var onSingleTap: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onZoomChanged: onZoomChanged, onSingleTap: onSingleTap) }

    func makeUIView(context: Context) -> PhotoViewport {
        let view = PhotoViewport(frame: .zero)
        view.delegate = context.coordinator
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
