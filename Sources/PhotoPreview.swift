import Photos
import SwiftUI
import UIKit

struct StitchPreviewRoute: Identifiable {
    enum Content {
        case screenshot(PHAsset, Int, Int)
        case stitched(UIImage)
    }
    let content: Content
    let id = UUID()
}

struct ScreenshotPreviewView: View {
    let asset: PHAsset
    let title: String
    let onClose: () -> Void
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZoomablePhotoPreview(image: image, title: title, failed: failed, onClose: onClose)
            .task {
                do {
                    image = UIImage(cgImage: try await ScreenshotBatchStore.originalImage(for: asset))
                } catch { failed = true }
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

    func centerPhoto() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }
}

private struct PhotoScrollView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        uiView.setImage(image)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? PhotoViewport)?.photo
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? PhotoViewport)?.centerPhoto()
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
