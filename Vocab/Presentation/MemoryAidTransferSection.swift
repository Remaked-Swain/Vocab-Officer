import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings section that exports the words waiting for an aid and imports the
/// finished aids. The user picks both files; nothing is sent anywhere.
struct MemoryAidTransferSection: View {
    @Environment(\.modelContext) private var context
    @State private var exportDocument: MemoryAidRequestDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var isWorking = false
    @State private var exportedWordCount = 0
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        Section("암기 도움 파일") {
            Text("암기 도움이 필요한 단어를 파일로 내보내고, 작성된 암기 도움을 가져옵니다. 가져온 내용은 iCloud 동기화를 통해 iPhone에서도 볼 수 있습니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Button("필요한 단어 내보내기…") {
                    Task { await prepareExport() }
                }
                .fileExporter(
                    isPresented: $isExporting,
                    document: exportDocument,
                    contentType: .json,
                    defaultFilename: "vocab-memory-aid-request"
                ) { result in
                    finishExport(result)
                }

                Button("암기 도움 가져오기…") { isImporting = true }
                    .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                        Task { await importAids(from: result) }
                    }
            }
            .disabled(isWorking)

            Text("내보낸 파일에는 단어, 뜻, 식별값, 복습 우선순위만 들어 있습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if isWorking {
                ProgressView("암기 도움 파일을 처리하는 중입니다.")
            }
            if let message {
                Label(message, systemImage: isError ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(isError ? .red : .green)
            }
        }
    }

    private func prepareExport() async {
        await perform {
            let request = try await MemoryAidTransfer.request(in: context.container)
            exportDocument = MemoryAidRequestDocument(data: try request.encoded())
            exportedWordCount = request.words.count
            isExporting = true
        }
    }

    private func finishExport(_ result: Result<URL, any Error>) {
        exportDocument = nil
        switch result {
        case .success: show("\(exportedWordCount)개 단어를 내보냈습니다.")
        case .failure(let error): show(error.localizedDescription, isError: true)
        }
    }

    private func importAids(from result: Result<URL, any Error>) async {
        await perform {
            let data = try await MemoryAidResultFile.data(at: result.get())
            let summary = try await MemoryAidTransfer.importResults(from: data, into: context.container)
            show(summary.message, isError: summary.importedCount == 0)
        }
    }

    private func perform(_ work: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await work()
        } catch {
            show(error.localizedDescription, isError: true)
        }
    }

    private func show(_ text: String, isError: Bool = false) {
        message = text
        self.isError = isError
    }
}

private extension MemoryAidImportSummary {
    static let listedTermLimit = 5

    var message: String {
        var parts = ["암기 도움 \(importedCount)개를 가져왔습니다."]
        if changedWordCount > 0 {
            parts.append("내보낸 뒤 단어나 뜻이 바뀐 \(changedWordCount)개는 건너뛰었습니다.")
        }
        if missingWordCount > 0 {
            parts.append("단어장에 없는 \(missingWordCount)개는 건너뛰었습니다.")
        }
        if !rejectedTerms.isEmpty {
            let listed = rejectedTerms.prefix(Self.listedTermLimit).joined(separator: ", ")
            let suffix = rejectedTerms.count > Self.listedTermLimit ? " 등" : ""
            parts.append("작성 규칙에 맞지 않는 \(rejectedTerms.count)개는 제외했습니다: \(listed)\(suffix).")
        }
        return parts.joined(separator: " ")
    }
}

private struct MemoryAidRequestDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
