import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Hands the recognized text to Claude as a file and applies the corrected
/// words with their memory aids. Nothing is sent or saved from here.
struct IntakeCorrectionSection: View {
    let session: IntakeDraftSession

    @Environment(\.modelContext) private var context
    @State private var exportDocument: JSONFileDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var isWorking = false

    var body: some View {
        GroupBox("Claude 교정과 암기 도움") {
            VStack(alignment: .leading, spacing: 12) {
                Text("인식 결과를 내보내 Claude에게 원본 이미지와 함께 맡기고, 교정된 단어와 암기 도움을 적용합니다. 저장은 확인한 뒤 직접 합니다.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                HStack {
                    Group {
                        Button("Claude용으로 내보내기…") {
                            Task { await prepareExport() }
                        }
                        .fileExporter(
                            isPresented: $isExporting,
                            document: exportDocument,
                            contentType: .json,
                            defaultFilename: "vocab-intake-request"
                        ) { result in
                            finishExport(result)
                        }

                        Button("교정 결과 적용…") { isImporting = true }
                            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                                Task { await apply(result) }
                            }
                    }
                    .disabled(session.pastedText.isEmpty)

                    if session.hasCorrection {
                        Button("적용 전으로 되돌리기") { session.undoCorrection() }
                    }
                    if isWorking {
                        ProgressView().controlSize(.small)
                    }
                }
                .disabled(isWorking || session.isRecognizingText)

                if session.hasCorrection {
                    IntakeCorrectionList(items: session.correctionItems)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func prepareExport() async {
        await perform {
            exportDocument = JSONFileDocument(data: try await session.request(in: context.container).encoded())
            isExporting = true
        }
    }

    private func finishExport(_ result: Result<URL, any Error>) {
        exportDocument = nil
        switch result {
        case .success: session.show("인식 결과를 내보냈습니다. 교정 결과를 적용할 때까지 입력 내용을 바꾸지 마세요.")
        case .failure(let error): session.show(error.localizedDescription, isError: true)
        }
    }

    private func apply(_ result: Result<URL, any Error>) async {
        await perform {
            let file = try await IntakeResultFile.read(at: result.get())
            try await session.apply(file, in: context.container)
        }
    }

    private func perform(_ work: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work()
        } catch {
            session.show(error.localizedDescription, isError: true)
        }
    }
}

/// Every corrected row, the ones that need a look first.
private struct IntakeCorrectionList: View {
    let items: [IntakeCorrectionItem]

    private static let height: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summary)
                .font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { IntakeCorrectionRow(item: $0) }
                }
            }
            .frame(height: Self.height)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.quaternary, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("교정 결과")
    }

    private var summary: String {
        var editedCount = 0, addedCount = 0, removedCount = 0, noteCount = 0, readyCount = 0
        for item in items {
            switch item.kind {
            case .unchanged: break
            case .edited: editedCount += 1
            case .added: addedCount += 1
            case .removed: removedCount += 1
            }
            if item.note != nil { noteCount += 1 }
            if item.hasAid { readyCount += 1 }
        }
        return "확인 필요 \(noteCount) · 교정 \(editedCount) · 추가 \(addedCount) · 제외 \(removedCount)"
            + " · 암기 도움 \(readyCount)/\(items.count - removedCount)"
    }
}

private struct IntakeCorrectionRow: View {
    let item: IntakeCorrectionItem

    @State private var showsAid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if let note = item.note {
                        Label("확인 필요: \(note)", systemImage: "questionmark.circle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    if case .edited(let original) = item.kind {
                        Text(original)
                            .strikethrough()
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("교정 전 \(original)")
                    }
                    Text(item.text.replacingOccurrences(of: "\t", with: "  "))
                        .strikethrough(item.kind == .removed)
                }
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                Spacer()
                if let kindLabel {
                    Text(kindLabel).font(.callout.weight(.medium))
                }
                if let aidLabel {
                    Text(aidLabel).font(.callout).foregroundStyle(aidIsLost ? .orange : .secondary)
                }
                if item.aidMarkdown != nil {
                    Button(showsAid ? "접기" : "암기 도움 보기") { showsAid.toggle() }
                        .accessibilityLabel("\(item.term) 암기 도움 \(showsAid ? "접기" : "보기")")
                }
            }
            if showsAid, let markdown = item.aidMarkdown, let aid = MemoryAidQualityGate.parsed(markdown) {
                MemoryAidContentView(aid: aid)
            }
        }
        .padding(8)
    }

    private var kindLabel: String? {
        switch item.kind {
        case .unchanged: nil
        case .edited: "교정"
        case .added: "추가"
        case .removed: "제외"
        }
    }

    private var aidLabel: String? {
        switch item.aidState {
        case nil: nil
        case .ready: "함께 저장"
        case .replacing: "기존 암기 도움을 교체"
        case .alreadyStored: "암기 도움 있음"
        case .missing: "암기 도움 없음"
        case .rejected: "암기 도움이 작성 규칙에 맞지 않아 제외"
        case .outdated: "단어나 뜻이 달라 암기 도움 제외"
        }
    }

    private var aidIsLost: Bool {
        item.aidState == .rejected || item.aidState == .outdated
    }
}
