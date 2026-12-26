import SwiftData
import SwiftUI

/// Opens the aid prepared on the Mac. The iPhone only reads it: no request,
/// and no wait for the network beyond the ordinary iCloud sync.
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
    let word: WordSummary

    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @Environment(\.dismiss) private var dismiss
    @State private var phase = MemoryAidPhase.loading

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(word.meaningsText)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    if let aid = phase.aid {
                        MemoryAidContentView(aid: aid.content)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .overlay {
                MemoryAidPlaceholder(phase: phase, missingHint: "Mac에서 만들어지면 표시됩니다.")
            }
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
            let loaded = await MemoryAidPhase.load(word, in: context.container)
            guard !Task.isCancelled else { return }
            phase = loaded
        }
    }
}
