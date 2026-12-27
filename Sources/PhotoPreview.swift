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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(assets.indices, id: \.self) { page in
                    ScreenshotPage(asset: assets[page],
                                   thumbnail: thumbnails[assets[page].localIdentifier],
                                   active: page == index) { isZoomed in
                        if page == index { zoomed = isZoomed }
                    }
                    .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .scrollDisabled(zoomed)
            .onChange(of: index) { _, _ in zoomed = false }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            HStack {
                Text("截图 \(index + 1) / \(assets.count)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭预览")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
    }
}

private struct ScreenshotPage: View {
    let asset: PHAsset
    let thumbnail: UIImage?
    let active: Bool
    let onZoomChanged: (Bool) -> Void
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let displayed = image ?? thumbnail {
                PhotoScrollView(image: displayed, onZoomChanged: onZoomChanged)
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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                PhotoScrollView(image: image)
                    .ignoresSafeArea()
            } else if failed {
                ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .overlay(alignment: .top) {
            HStack {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                Button {
                    if let onClose { onClose() } else { dismiss() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭预览")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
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

    func makeCoordinator() -> Coordinator { Coordinator(onZoomChanged: onZoomChanged) }

    func makeUIView(context: Context) -> PhotoViewport {
        let view = PhotoViewport(frame: .zero)
        view.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        view.addGestureRecognizer(tap)
        view.setImage(image)
        return view
    }

    func updateUIView(_ uiView: PhotoViewport, context: Context) {
        context.coordinator.onZoomChanged = onZoomChanged
        uiView.setImage(image)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onZoomChanged: ((Bool) -> Void)?
        init(onZoomChanged: ((Bool) -> Void)?) { self.onZoomChanged = onZoomChanged }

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
