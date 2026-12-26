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
                                    Group {
                                        if let image = UIImage(contentsOfFile: record.url.path) {
                                            Image(uiImage: image).resizable().scaledToFill()
                                        } else { Color.gray.opacity(0.15) }
                                    }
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
        .sheet(item: $selected) { record in HistoryPreview(record: record) }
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

private struct HistoryPreview: View {
    let record: StitchedRecord
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ZStack {
                StitchBackdrop()
                if let image = UIImage(contentsOfFile: record.url.path) {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: image).resizable().scaledToFit().padding(16)
                    }
                }
            }
            .navigationTitle("长图预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}
