import ImageIO
import SwiftUI
import UIKit

struct HistoryView: View {
    @State private var records: [StitchedRecord] = []
    @State private var selected: StitchedRecord?
    @State private var confirmClear = false

    var body: some View {
        ZStack {
            StitchBackdrop()
            Group {
                if records.isEmpty {
                    ContentUnavailableView("还没有拼接记录", systemImage: "square.stack", description: Text("完成的长图会保存在这里。"))
                } else {
                    List {
                        ForEach(records) { record in
                            Button { selected = record } label: {
                                HStack(spacing: 14) {
                                    HistoryThumbnail(url: record.url)
                                    .frame(width: 58, height: 76).clipShape(RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                                        Text("\(record.width) × \(record.height) · \(ByteCountFormatter.string(fromByteCount: Int64(record.bytes), countStyle: .file))")
                                            .font(.system(size: 8)).foregroundStyle(.secondary)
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
            ZoomablePhotoPreview(image: UIImage(contentsOfFile: record.url.path), title: "拼接长图", onClose: { selected = nil })
        }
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


/// Decode only a small thumbnail in the list; opening a record still loads the original.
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
