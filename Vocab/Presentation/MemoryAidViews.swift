import SwiftData
import SwiftUI

/// Opens the stored aid. The app never writes one itself: aids arrive with an
/// intake correction or a file import.
struct WordMemoryAidButton: View {
    let word: WordSummary
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "sparkles")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("암기 도움 보기")
        .accessibilityLabel("\(word.term) 암기 도움 보기")
        .sheet(isPresented: $isPresented) {
            WordMemoryAidSheet(word: word)
        }
    }
}

private struct WordMemoryAidSheet: View {
    let word: WordSummary

    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @Environment(\.dismiss) private var dismiss
    @State private var phase = MemoryAidPhase.loading

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("암기 도움")
                        .font(.title.weight(.semibold))
                    Text(word.term)
                        .font(.title2.weight(.bold))
                    Text(word.meaningsText)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("닫기") { dismiss() }
                    .controlSize(.large)
            }

            if let aid = phase.aid {
                FeedbackPanel(items: [
                    FeedbackItem(
                        text: "저장된 암기 도움 · \(aid.author) · \(aid.writtenAt.formatted(date: .omitted, time: .standard))",
                        systemImage: "checkmark.circle",
                        color: .green
                    )
                ])
                .accessibilityLabel("암기 도움 상태 안내")
            }

            ScrollView {
                if let aid = phase.aid {
                    MemoryAidContentView(aid: aid.content)
                }
            }
            .frame(maxHeight: .infinity)
            .overlay {
                MemoryAidPlaceholder(
                    phase: phase,
                    missingHint: "단어 등록 때 Claude 교정 결과를 적용하거나, 설정에서 암기 도움 파일을 가져오면 표시됩니다."
                )
            }
        }
        .padding(28)
        .frame(minWidth: 560, minHeight: 520)
        // Reloads when an import brings the aid while the sheet is open.
        .task(id: storeRevision) {
            let loaded = await MemoryAidPhase.load(word, in: context.container)
            guard !Task.isCancelled else { return }
            phase = loaded
        }
    }
}
