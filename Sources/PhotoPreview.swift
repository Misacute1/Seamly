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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(zoom)
                        .offset(offset)
                        .gesture(MagnificationGesture()
                            .onChanged { value in zoom = min(5, max(1, lastZoom * value)) }
                            .onEnded { _ in lastZoom = zoom; if zoom == 1 { offset = .zero; dragStart = .zero } })
                        .simultaneousGesture(DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                guard zoom > 1 else { return }
                                offset = CGSize(width: dragStart.width + value.translation.width,
                                                height: dragStart.height + value.translation.height)
                            }
                            .onEnded { _ in dragStart = offset })
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                zoom = zoom > 1 ? 1 : 2
                                lastZoom = zoom
                                if zoom == 1 { offset = .zero; dragStart = .zero }
                            }
                        }
                } else if failed {
                    ContentUnavailableView("图片读取失败", systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white).controlSize(.large)
                }
                VStack {
                    HStack {
                        Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        Button {
                            if let onClose { onClose() } else { dismiss() }
                        } label: {
                            Group {
                                if reduceTransparency {
                                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white).frame(width: 42, height: 42)
                                        .background(.white.opacity(0.18), in: Circle())
                                        .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                                } else {
                                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white).frame(width: 42, height: 42)
                                        .background(.black.opacity(0.28), in: Circle())
                                        .overlay(Circle().strokeBorder(.white.opacity(0.42), lineWidth: 1))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(Circle())
                        .zIndex(2)
                        .tint(.white)
                        .accessibilityLabel("关闭预览")
                    }
                    Spacer()
                    Group {
                        if reduceTransparency {
                            Text("双指缩放 · 双击放大 · 放大后可拖动")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(.white.opacity(0.16), in: Capsule())
                        } else {
                            Text("双指缩放 · 双击放大 · 放大后可拖动")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .glassEffect(.clear, in: .capsule)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
    }
}
