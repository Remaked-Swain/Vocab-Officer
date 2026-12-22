import SwiftData
import SwiftUI

/// Opens the aid prepared on the Mac. The iPhone only reads it: no key, no
/// request, and no wait for the network beyond the ordinary iCloud sync.
struct VocabIOSMemoryAidButton: View {
    let word: WordSummary
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "sparkles")
                .frame(minWidth: 28, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("\(word.term) 암기 도움 보기")
        .sheet(isPresented: $isPresented) {
            VocabIOSMemoryAidSheet(word: word)
        }
    }
}

private struct VocabIOSMemoryAidSheet: View {
    private enum Phase {
        case loading
        case loaded(StoredMemoryAid?)
        case failed(String)
    }

    let word: WordSummary

    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(word.meaningsText)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    if case .loaded(let aid?) = phase {
                        MemoryAidContentView(aid: aid.content)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .overlay { placeholder }
            .navigationTitle(word.term)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Reloads when a sync import brings the aid while the sheet is open.
        .task(id: storeRevision) {
            do {
                let aid = try await MemoryAidReader.aid(for: word, in: context.container)
                guard !Task.isCancelled else { return }
                phase = .loaded(aid)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        switch phase {
        case .loading:
            PageLoadingView()
        case .loaded(nil):
            ContentUnavailableView(
                "아직 암기 도움이 없습니다",
                systemImage: "sparkles",
                description: Text("Mac에서 만들어지면 표시됩니다.")
            )
        case .failed(let message):
            ContentUnavailableView(
                "암기 도움을 불러오지 못했습니다",
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )
        case .loaded:
            EmptyView()
        }
    }
}
