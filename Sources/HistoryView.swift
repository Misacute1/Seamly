import ImageIO
import Photos
import SwiftUI
import UIKit

struct HistoryView: View {
    @State private var records: [StitchedRecord] = []
    @State private var selected: StitchedRecord?
    @State private var confirmClear = false
    @State private var query = ""
    @State private var statusText: String?

    private var filtered: [StitchedRecord] {
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.date.formatted(date: .abbreviated, time: .shortened).contains(query)
                || "\($0.width) × \($0.height)".contains(query)
        }
    }

    var body: some View {
        ZStack {
            StitchBackdrop()
            Group {
                if records.isEmpty {
                    ContentUnavailableView("还没有拼接记录", systemImage: "square.stack", description: Text("完成的长图会保存在这里。"))
                } else {
                    List {
                        ForEach(filtered) { record in
                            Button { selected = record } label: {
                                HStack(spacing: 14) {
                                    HistoryThumbnail(url: record.url)
                                    .frame(width: 58, height: 76).clipShape(RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                                        Text("\(record.width) × \(record.height) · \(ByteCountFormatter.string(fromByteCount: Int64(record.bytes), countStyle: .file))")
                                            .font(.system(size: 12)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.white.opacity(0.72))
                        }
                        .onDelete(perform: delete)
                    }
                    .scrollContentBackground(.hidden)
                    .listStyle(.insetGrouped)
                    .searchable(text: $query, prompt: "搜索长图")
                }
            }
        }
        .navigationTitle("拼接历史")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) { confirmClear = true }
                }
            }
        }
        .onAppear { records = StitchHistory.load() }
        .fullScreenCover(item: $selected) { record in
            HistoryDetailView(record: record,
                              onClose: { selected = nil },
                              onDelete: {
                                  try? StitchHistory.delete(record)
                                  records = StitchHistory.load()
                                  selected = nil
                              },
                              onStatus: { statusText = $0 })
        }
        .alert("提示", isPresented: Binding(get: { statusText != nil }, set: { if !$0 { statusText = nil } })) {
            Button("好", role: .cancel) { statusText = nil }
        } message: { Text(statusText ?? "") }
        .confirmationDialog("清空所有拼接记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) {
                for record in records { try? StitchHistory.delete(record) }
                records = StitchHistory.load()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets { try? StitchHistory.delete(records[index]) }
        records = StitchHistory.load()
    }
}


/// Decode only a small thumbnail in the list; opening a record loads the original.
private struct HistoryThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.gray.opacity(0.15)
            }
        }
        .task(id: url) {
            image = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 240
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                else { return nil }
                return UIImage(cgImage: cgImage)
            }.value
        }
    }
}

/// build21 history detail actions restored: save to Photos, share, delete.
private struct HistoryDetailView: View {
    let record: StitchedRecord
    let onClose: () -> Void
    let onDelete: () -> Void
    let onStatus: (String) -> Void
    @State private var confirmDelete = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ZoomablePhotoPreview(image: UIImage(contentsOfFile: record.url.path),
                                 title: "拼接长图", onClose: onClose)
            HStack(spacing: 10) {
                Button { Task { await save() } } label: {
                    Label("保存到照片", systemImage: "arrow.down.to.line")
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                ShareLink(item: record.url) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash").frame(width: 52, height: 46)
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
        }
        .confirmationDialog("删除这张长图", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        }
    }

    private func save() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            onStatus("没有照片图库的添加权限，请在系统设置中允许保存。")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: record.url)
            }
            onStatus("长图已保存到系统照片图库。")
        } catch {
            onStatus("保存失败：\(error.localizedDescription)")
        }
    }
}
