import ImageIO
import Photos
import SwiftUI
import UIKit

struct HistoryView: View {
    @State private var records: [SeamRecord] = []
    @State private var selected: SeamRecord?
    @State private var confirmClear = false
    @State private var query = ""
    @State private var statusText: String?
    @State private var chrome = ScrollChromeTracker()
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss

    /// History scan (directory + image props per file) off the main
    /// actor: with many long images onAppear froze the push
    /// transition. Generation guard drops stale loads.
    @State private var loadGeneration = 0
    /// False until the first scan lands: records starts empty, so
    /// without this the empty-state card flashed on every open
    /// before the real list replaced it.
    @State private var hasLoaded = false
    private func reload() {
        loadGeneration += 1
        let generation = loadGeneration
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                SeamHistory.load()
            }.value
            if generation == loadGeneration {
                records = loaded
                hasLoaded = true
            }
        }
    }

    private var filtered: [SeamRecord] {
        // Fold full-width input ("２０２７", "１３２０ｘ…") to
        // half-width like searchText does, or it never matches.
        let folded = query.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? query
        let trimmed = folded.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return records }
        // Tokenised AND search: "2027 长图" or "1320 长图" never
        // matched as one substring (the words sit in different
        // parts of searchText), so multi-word queries always came
        // back empty. Every token must appear somewhere instead.
        let tokens = trimmed
            // Chinese queries glue words together: "长图2027" /
            // "1320x2868长图" tokenised as one substring and
            // matched nothing, though both halves are in
            // searchText. Split the 长图 keyword out first.
            .replacingOccurrences(of: "长图", with: " 长图 ")
            .replacingOccurrences(of: "×", with: "x")
            // "1320*2868" is how dimensions get typed on a plain
            // keyboard; only the ×/x forms matched before.
            .replacingOccurrences(of: "*", with: "x")
            // Thousand separators ("1,320x2,868") never matched
            // the separator-free search text. Strip only commas
            // followed by exactly three digits: stripping every
            // comma turned a decimal-comma size ("3,2mb") into
            // "32mb", which matches nothing.
            .replacingOccurrences(of: ",(?=\\d{3}(\\D|$))", with: "",
                                  options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return records.filter { record in
            tokens.allSatisfy { record.searchText.contains($0) }
        }
    }

    var body: some View {
        // Filter + total once per render: `filtered` tokenises
        // and scans every record, and body read it three times
        // (empty check, list, count capsule) plus a reduce for
        // the size capsule on every keystroke/render.
        let filteredRecords = filtered
        let totalBytes = records.reduce(0) { $0 + $1.bytes }
        return ZStack {
            SeamBackdrop()
            Group {
                if !hasLoaded {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(Color(red: 0.92, green: 0.36, blue: 0.62))
                        Text("正在读取拼接记录…")
                            .font(.seam(15)).foregroundStyle(SeamStyle.secondaryInk)
                    }
                    .padding(24)
                    .seamCard(radius: 28)
                    .padding(.horizontal, 20)
                    .padding(.top, 128)
                } else if records.isEmpty {
                    ContentUnavailableView {
                        Label("还没有拼接记录", systemImage: "square.stack")
                            .foregroundStyle(LinearGradient(
                                colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                         Color(red: 0.58, green: 0.42, blue: 0.96)],
                                startPoint: .leading, endPoint: .trailing))
                    } description: {
                        Text("完成的长图会保存在这里。")
                    }
                        .padding(24)
                        .seamCard(radius: 28)
                        .padding(.horizontal, 20)
                        .padding(.top, 128)
                        .font(.seam(15))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(Color(red: 0.92, green: 0.36, blue: 0.62))
                                TextField("", text: $query, prompt: Text("搜索日期、尺寸或大小").foregroundStyle(SeamStyle.secondaryInk)).textFieldStyle(.plain).font(.seam(15)).submitLabel(.search).autocorrectionDisabled().focused($searchFocused)
                                    // Search key did nothing: the
                                    // keyboard stayed up covering
                                    // the results it just filtered.
                                    .onSubmit { searchFocused = false }
                                if !query.isEmpty {
                                    Button { query = "" } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .frame(width: 28, height: 28)
                                            .glassEffect(.clear.interactive(), in: .circle)
                                            .foregroundStyle(LinearGradient(
                                                colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                                         Color(red: 0.62, green: 0.50, blue: 0.98)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("清除搜索")
                                }
                            }
                            .padding(.horizontal, 14).frame(height: 44)
                            .seamCard(radius: 16)
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(LinearGradient(
                                    colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                             Color(red: 0.62, green: 0.50, blue: 0.98)],
                                    startPoint: .leading, endPoint: .trailing),
                                    lineWidth: 1.4)
                                .opacity(searchFocused ? 0.85 : 0)
                                .allowsHitTesting(false))
                            .animation(.easeInOut(duration: 0.2), value: searchFocused)
                            if filteredRecords.isEmpty {
                                // Same glass card as the empty-history
                                // state; bare text floating on the
                                // backdrop read as a broken page.
                                ContentUnavailableView("没找到长图", systemImage: "magnifyingglass", description: Text("换个日期、尺寸或大小试试。"))
                                    .padding(24)
                                    .seamCard(radius: 28)
                                    .font(.seam(15))
                                    .padding(.top, 24)
                            }
                            ForEach(filteredRecords) { record in
                                Button { selected = record } label: {
                                    HStack(spacing: 14) {
                                        HistoryThumbnail(url: record.url, revision: record.bytes, modified: record.date)
                                        .frame(width: 58, height: 76).clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12)
                                            .strokeBorder(LinearGradient(
                                                colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                         Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.seam(15)).foregroundStyle(SeamStyle.ink)
                                            HStack(spacing: 6) {
                                                Text("\(record.width) × \(record.height) · \(ByteCountFormatter.string(fromByteCount: Int64(record.bytes), countStyle: .file))")
                                                    .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                                                Text(record.url.pathExtension.uppercased())
                                                    .font(.seam(10))
                                                    .foregroundStyle(LinearGradient(
                                                        colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                                                 Color(red: 0.58, green: 0.42, blue: 0.96)],
                                                        startPoint: .leading, endPoint: .trailing))
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .glassEffect(.clear, in: Capsule())
                                                    .overlay(Capsule().strokeBorder(
                                                        LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                                                Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                                       startPoint: .leading, endPoint: .trailing),
                                                        lineWidth: 1))
                                                if record.width > 0, record.height > record.width * 2 {
                                                    Text("长图")
                                                        .font(.seam(10))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                                        .background(LinearGradient(
                                                            colors: [Color(red: 0.96, green: 0.45, blue: 0.72),
                                                                     Color(red: 0.62, green: 0.50, blue: 0.98)],
                                                            startPoint: .leading, endPoint: .trailing),
                                                            in: Capsule())
                                                }
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(LinearGradient(
                                                colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                                         Color(red: 0.58, green: 0.42, blue: 0.96)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 28, height: 28)
                                            .glassEffect(.clear, in: .circle)
                                            .overlay(Circle().strokeBorder(
                                                LinearGradient(colors: [Color(red: 0.96, green: 0.45, blue: 0.72).opacity(0.55),
                                                                        Color(red: 0.62, green: 0.50, blue: 0.98).opacity(0.55)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                                lineWidth: 1))
                                    }
                                    .padding(12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(record.date.formatted(date: .abbreviated, time: .shortened))，\(record.width) × \(record.height)")
                                .seamCard(radius: 20, interactive: true)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        do {
                                            try SeamHistory.delete(record)
                                        } catch {
                                            statusText = "这张没删掉：\(error.localizedDescription)"
                                        }
                                        reload()
                                    } label: { Label("删除", systemImage: "trash") }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 128)
                        .padding(.bottom, 32)
                    }
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y
                    } action: { oldOffset, newOffset in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            chrome.update(oldOffset: oldOffset, newOffset: newOffset)
                        }
                    }
                }
            }
        }
        // Cascade ink to labels with no explicit colour
        // (search field, empty-state description inherited
        // system black over a custom pink background).
        .foregroundStyle(SeamStyle.ink)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            // Single floating small square, not a wide bar:
            // the back square is always there and always
            // tappable (52pt hit area, topmost layer, nothing
            // over it); scrolling down hides the title/count/
            // clear extras leaving just that one square,
            // scrolling up (or reaching the top) brings the
            // compact extras back beside it — never a
            // full-width capsule pressing on the list. The
            // old wide bar's back chevron was a 36pt target
            // inside a glass card and read as un-tappable.
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    FloatingSquareButtonLabel(icon: "chevron.left")
                        .frame(width: 52, height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                if chrome.visible || records.isEmpty {
                    HStack(spacing: 8) {
                        Text("拼接历史").font(.seam(16))
                            .foregroundStyle(LinearGradient(
                                colors: [Color(red: 0.92, green: 0.36, blue: 0.62),
                                         Color(red: 0.58, green: 0.42, blue: 0.96)],
                                startPoint: .leading, endPoint: .trailing))
                            .seamReadableShadow()
                        if !records.isEmpty {
                            // While searching, the count is what
                            // is on screen, not the whole library.
                            Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "\(records.count) 张 · \(ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file))"
                                 : "找到 \(filteredRecords.count) 张")
                                .font(.seam(12)).foregroundStyle(SeamStyle.secondaryInk)
                                .seamReadableShadow()
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .seamCard(radius: 16)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                    if !records.isEmpty {
                        Button(role: .destructive) { confirmClear = true } label: {
                            FloatingSquareButtonLabel(icon: "trash")
                                .frame(width: 52, height: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空拼接记录")
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
            }
            .padding(.leading, 16)
            .padding(.top, 56)
            .zIndex(10)
        }
        .onAppear { reload() }
        .fullScreenCover(item: $selected) { record in
            HistoryDetailView(record: record,
                              onClose: { selected = nil },
                              onDelete: {
                                  do {
                                      try SeamHistory.delete(record)
                                  } catch {
                                      // Keep the detail open so its
                                      // own alert can say the delete
                                      // failed; closing silently
                                      // looked like it worked.
                                      return false
                                  }
                                  reload()
                                  selected = nil
                                  return true
                              },
                              onStatus: { statusText = $0 })
        }
        .alert("提示", isPresented: Binding(get: { statusText != nil }, set: { if !$0 { statusText = nil } })) {
            Button("好", role: .cancel) { statusText = nil }
        } message: { Text(statusText ?? "") }
        .confirmationDialog("清空所有拼接记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) {
                // deleteAll also removes corrupt files load()
                // filtered out of the list; deleting only the
                // loaded records left those behind forever.
                // Off the main actor: unlinking a large history
                // froze the page until every file was gone.
                // Clear the list optimistically; reload after
                // brings back anything that failed to delete.
                records = []
                Task {
                    let failed = await Task.detached(priority: .userInitiated) {
                        SeamHistory.deleteAll()
                    }.value
                    reload()
                    if failed > 0 { statusText = "有 \(failed) 张没删掉，还在列表里。" }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}


/// Decode only a small thumbnail in the list; opening a record loads the original.
private struct HistoryThumbnail: View {
    let url: URL
    /// File size as a content revision: seam-adjust overwrites the
    /// same URL, and a task keyed on the URL alone kept showing
    /// the pre-adjust thumbnail in history.
    let revision: Int
    /// mtime too: a seam-adjust overwrite with the same byte count
    /// kept the stale thumbnail when keyed on size alone.
    let modified: Date
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                // Top-aligned crop: scaledToFill centred the
                // overflow, so a long image's thumbnail showed a
                // slice from its middle instead of its head —
                // the part that identifies it in the list.
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 58, height: 76, alignment: .top)
                    .clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.98, green: 0.88, blue: 0.93),
                                            Color(red: 0.90, green: 0.88, blue: 0.99)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(SeamStyle.pink.opacity(0.55))
                }
            }
        }
        .task(id: "\(url.path)|\(revision)|\(modified.timeIntervalSince1970)") {
            // Keep the previous thumbnail while the new revision
            // decodes: nil-ing first flashed the placeholder
            // gradient on every seam-adjust overwrite. A failed
            // decode still replaces it with the placeholder below.
            let decoded: UIImage? = await Task.detached(priority: .utility) {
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
            // The cell may have been reused for another record while
            // decoding; assigning then would flash the wrong thumbnail.
            guard !Task.isCancelled else { return }
            image = decoded
        }
    }
}

/// build21 history detail actions restored: save to Photos, share, delete.
private struct HistoryDetailView: View {
    let record: SeamRecord
    let onClose: () -> Void
    let onDelete: () -> Bool
    let onStatus: (String) -> Void
    @State private var confirmDelete = false
    @State private var chromeVisible = true
    // Save feedback must alert from inside the cover: the parent
    // list's alert is underneath this fullScreenCover and only
    // appeared after dismissing, so 保存 looked like it did nothing.
    @State private var statusText: String?
    // Decoded once: UIImage(contentsOfFile:) in body re-decoded the
    // whole long image on every chrome toggle / re-render.
    @State private var image: UIImage?
    @State private var decodeFailed = false
    @State private var isSavingToPhotos = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ZoomablePhotoPreview(image: image,
                                 // Date + dimensions, not a generic
                                 // label: with several long images
                                 // in history the detail title said
                                 // nothing about which one is open.
                                 title: "\(record.date.formatted(date: .abbreviated, time: .shortened)) · \(record.width)×\(record.height)",
                                 failed: decodeFailed, onClose: onClose,
                                 chromeVisible: $chromeVisible)
            // Clear liquid-glass capsules, same as the result preview
            // toolbar. No dark/black capsule background. Tied to the
            // same chrome visibility as the top bar: tapping the image
            // (outside the menu) collapses both, tapping again brings
            // them back. Before this the bottom menu lived outside
            // ZoomablePhotoPreview's own state and never collapsed.
            if chromeVisible {
            HStack(spacing: 10) {
                Button { Task { await save() } } label: {
                    ResultToolbarLabel(title: isSavingToPhotos ? "保存中…" : "保存到照片",
                                       icon: "arrow.down.to.line", loading: isSavingToPhotos)
                }
                .buttonStyle(.plain)
                .disabled(isSavingToPhotos)
                ShareLink(item: record.url) {
                    ResultToolbarLabel(title: "分享", icon: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
                Button(role: .destructive) { confirmDelete = true } label: {
                    ResultToolbarLabel(title: "删除", icon: "trash")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 34)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .task(id: "\(record.url.path)|\(record.bytes)|\(record.date.timeIntervalSince1970)") {
            image = nil
            decodeFailed = false
            let decoded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: record.url.path)
            }.value
            // Same stale-assign guard as the thumbnail: a record
            // switch mid-decode must not flash the previous image.
            guard !Task.isCancelled else { return }
            image = decoded
            // A corrupt/truncated history file spun forever on the
            // loading indicator with no way to tell it had failed.
            decodeFailed = decoded == nil
        }
        .alert("提示", isPresented: Binding(get: { statusText != nil }, set: { if !$0 { statusText = nil } })) {
            Button("好", role: .cancel) { statusText = nil }
        } message: { Text(statusText ?? "") }
        .confirmationDialog("删除这张长图", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if !onDelete() { statusText = "这张没删掉，还在拼接历史里。" }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func save() async {
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            statusText = "没有照片图库的添加权限，请在系统设置中允许保存。"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: record.url)
            }
            statusText = "长图已保存到系统照片图库。"
        } catch {
            statusText = "保存失败：\(error.localizedDescription)"
        }
    }
}
