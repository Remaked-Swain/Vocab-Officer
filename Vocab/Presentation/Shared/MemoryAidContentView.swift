import SwiftData
import SwiftUI

/// Loading state of one word's stored aid, shared by both platforms' sheets.
enum MemoryAidPhase {
    case loading
    case loaded(StoredMemoryAid?)
    case failed(String)

    var aid: StoredMemoryAid? {
        guard case .loaded(let aid) = self else { return nil }
        return aid
    }

    static func load(_ word: WordSummary, in container: ModelContainer) async -> MemoryAidPhase {
        do {
            return .loaded(try await MemoryAidReader.aid(for: word, in: container))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// What a sheet shows in place of the sections while there are none.
struct MemoryAidPlaceholder: View {
    let phase: MemoryAidPhase
    /// How an aid for this word comes about on this platform.
    let missingHint: String

    var body: some View {
        switch phase {
        case .loading:
            PageLoadingView()
        case .loaded(nil):
            ContentUnavailableView(
                "아직 암기 도움이 없습니다",
                systemImage: "sparkles",
                description: Text(missingHint)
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

/// The sections an aid has, in reading order; absent sections leave no gap.
struct MemoryAidContentView: View {
    let aid: MemoryAidQualityGate.ParsedMemoryAid

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MemoryAidSectionCard(title: "한줄 기억", content: aid.hook, accent: .blue)
            if let etymology = aid.etymology {
                MemoryAidSectionCard(title: "형태/어원", content: etymology, accent: .orange)
            }
            if let association = aid.association {
                MemoryAidSectionCard(title: "연상 포인트", content: association, accent: .purple)
            }
            MemoryAidSectionCard(
                title: "예문",
                content: aid.examples.map { "EN: \($0.english)\nKO: \($0.korean)" }.joined(separator: "\n\n"),
                accent: .green
            )
            if let comparison = aid.comparison {
                MemoryAidSectionCard(title: "비교", content: comparison, accent: .pink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MemoryAidSectionCard: View {
    let title: String
    let content: String
    let accent: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(accent)
            Text(content)
                .font(.body)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.08), in: shape)
        .overlay { shape.stroke(accent.opacity(0.18), lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}
