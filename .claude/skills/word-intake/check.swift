import Foundation

/// Checks a result file as the app will, before it is applied:
/// `check <request.json> <result.json>`. Reads both files, writes nothing.
@main
enum IntakeResultCheck {
    static func main() async {
        let paths = CommandLine.arguments.dropFirst()
        guard paths.count == 2, let requestPath = paths.first, let resultPath = paths.last else {
            fail("usage: check.sh <request.json> <result.json>")
        }
        do {
            let request = try JSONDecoder().decode(
                IntakeRequestFile.self, from: Data(contentsOf: URL(filePath: requestPath))
            )
            let file = try await IntakeResultFile.read(at: URL(filePath: resultPath))
            reportUnaccountedLines(of: file, for: request)
            let correction = try IntakeCorrection(file, correcting: request.lines.joined(separator: "\n"))
            report(correction, of: file, existingWords: request.existingWords)
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func reportUnaccountedLines(of file: IntakeResultFile, for request: IntakeRequestFile) {
        let sources = Set(file.rows.compactMap(\.source))
        let accounted = sources.union(file.removed)
        for line in sources.intersection(file.removed).sorted() { print("KEPT+REMOVED  \(line)") }
        for line in request.lines where !accounted.contains(line) { print("MISSING LINE  \(line)") }
        for line in accounted.subtracting(request.lines).sorted() { print("UNKNOWN LINE  \(line)") }
    }

    private static func report(
        _ correction: IntakeCorrection,
        of file: IntakeResultFile,
        existingWords: [IntakeExistingWord]
    ) {
        let drafts = file.rows.map { WordDraft(term: $0.term, meanings: $0.meanings.joined(separator: ", ")) }
        let items = IntakeCorrectionItem.items(of: correction, drafts: drafts, existingWords: existingWords)
        var problemCount = 0
        for item in items {
            switch item.aidState {
            case nil, .ready, .replacing, .alreadyStored: continue
            case .missing: print("NO AID        \(item.term)")
            case .outdated: print("NOT COVERED   \(item.term): the aid's meanings differ from the row's plus the stored ones")
            case .rejected: print("REJECTED      \(item.term): \(rejection(of: item.term, in: file))")
            }
            problemCount += 1
        }
        let notes = file.rows.filter { $0.note != nil }.count
        print("rows \(file.rows.count), removed \(file.removed.count), notes \(notes), aid problems \(problemCount)")
        exit(problemCount == 0 ? 0 : 1)
    }

    private static func rejection(of term: String, in file: IntakeResultFile) -> String {
        for row in file.rows where row.term == term {
            guard let aid = row.memoryAid else { continue }
            do {
                _ = try MemoryAidQualityGate.accept(aid.markdown, headword: term)
            } catch {
                return error.instruction
            }
        }
        return "unknown"
    }

    private static func fail(_ message: String) -> Never {
        print("FAILED        \(message)")
        exit(2)
    }
}
