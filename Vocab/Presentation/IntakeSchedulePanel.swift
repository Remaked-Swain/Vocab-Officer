import SwiftData
import SwiftUI

/// Target exam days live in this Mac's defaults: intake (the only consumer)
/// exists on macOS alone, so they need no CloudKit schema change.
enum TargetExamDays {
    static let storageKey = "intake.targetExamDays"

    static func decode(_ raw: String, calendar: StudyCalendar = StudyCalendar()) -> [String] {
        let days = raw.split(separator: ",").map(String.init).filter { calendar.date(forDayKey: $0) != nil }
        return Array(Set(days)).sorted()
    }

    /// Adds a day and drops past ones, so the stored list never grows stale.
    static func adding(_ day: String, to raw: String, today: String) -> String {
        encode((decode(raw) + [day]).filter { $0 >= today })
    }

    static func removing(_ day: String, from raw: String) -> String {
        encode(decode(raw).filter { $0 != day })
    }

    private static func encode(_ days: [String]) -> String {
        Array(Set(days)).sorted().joined(separator: ",")
    }
}

enum IntakeScheduleFeedback {
    static func items(for snapshot: IntakeScheduleSnapshot) -> [FeedbackItem] {
        let input = snapshot.input
        let schedule = snapshot.schedule
        var items: [FeedbackItem] = []
        if let examDay = schedule.nextExamDay, let finalDay = schedule.finalIntakeDay {
            items.append(FeedbackItem(
                text: "다음 시험 \(examDay) · 마지막 추가 권장일 \(finalDay)",
                systemImage: "calendar",
                color: .primary
            ))
        }
        if schedule.isIntakeClosed {
            items.append(FeedbackItem(
                text: "시험 전 마지막 추가 권장일이 지났습니다. 새 단어보다 복습과 장기정착 점검에 집중하세요.",
                systemImage: "exclamationmark.triangle",
                color: .orange
            ))
        } else if schedule.isNextIntakeAfterFinalDay, let finalDay = schedule.finalIntakeDay {
            items.append(FeedbackItem(
                text: "다음 추가 권장일이 마지막 추가 권장일(\(finalDay)) 이후입니다. \(finalDay)까지 추가하는 묶음이 시험 전 마지막 묶음입니다.",
                systemImage: "exclamationmark.triangle",
                color: .orange
            ))
        } else if let interval = schedule.intervalDays, let nextDay = schedule.recommendedIntakeDay {
            let timing = nextDay <= input.today ? "지금 추가해도 됩니다." : "다음 추가 권장일은 \(nextDay)입니다."
            items.append(FeedbackItem(
                text: "최근 \(input.observedDayCount)일 테스트량 기준으로 \(input.lastIntakeWordCount)개 묶음은 \(interval)일에 한 번 추가하는 것이 적절합니다. \(timing)",
                systemImage: "clock",
                color: .primary
            ))
        } else {
            items.append(FeedbackItem(
                text: "최근 \(VocabLibraryReadModel.intakeObservationDays)일 동안 완료한 테스트나 등록한 단어가 없어 권장 추가 주기를 계산할 수 없습니다.",
                systemImage: "clock",
                color: .secondary
            ))
        }
        if schedule.isMaintenanceBacklogged {
            let fewest = schedule.maintenanceMinimumReviewSessionCount
            let most = schedule.maintenanceReviewSessionCount
            let sessions = fewest == most ? "\(most)회" : "\(fewest)~\(most)회"
            let pace = schedule.maintenanceClearingDays.map { "(최근 학습 속도로 최대 \($0)일)" } ?? ""
            items.append(FeedbackItem(
                text: "밀린 장기정착 점검이 \(input.dueMaintenanceCount)개입니다. 복습 테스트를 \(sessions) 진행하면 모두 점검할 수 있습니다\(pace). 새 단어는 그 뒤에 추가하세요.",
                systemImage: "tray.full",
                color: .orange
            ))
        }
        return items
    }
}

/// Advice only: registration is never blocked by it.
struct IntakeSchedulePanel: View {
    private struct LoadKey: Hashable {
        let storeRevision: Int
        let targetExamDaysRaw: String
    }

    @Environment(\.modelContext) private var context
    @Environment(\.vocabStoreRevision) private var storeRevision
    @AppStorage(TargetExamDays.storageKey) private var targetExamDaysRaw = ""
    @State private var newExamDate = Date.now
    @State private var snapshot: IntakeScheduleSnapshot?
    @State private var loadError: String?

    private let calendar = StudyCalendar()

    var body: some View {
        GroupBox("목표 시험일과 추가 일정") {
            VStack(alignment: .leading, spacing: 12) {
                examDayEditor
                if let snapshot {
                    FeedbackPanel(items: IntakeScheduleFeedback.items(for: snapshot))
                        .accessibilityLabel("단어 추가 일정 안내")
                }
                if let loadError {
                    Text(loadError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
            .padding(10)
        }
        .task(id: LoadKey(storeRevision: storeRevision, targetExamDaysRaw: targetExamDaysRaw)) {
            await load()
        }
    }

    private var examDayEditor: some View {
        let today = calendar.dayKey(for: .now)
        let upcoming = TargetExamDays.decode(targetExamDaysRaw).filter { $0 >= today }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                DatePicker("시험일", selection: $newExamDate, in: Date.now..., displayedComponents: .date)
                    .frame(maxWidth: 260)
                Button("시험일 추가") {
                    targetExamDaysRaw = TargetExamDays.adding(
                        calendar.dayKey(for: newExamDate),
                        to: targetExamDaysRaw,
                        today: today
                    )
                }
            }
            if upcoming.isEmpty {
                Text("목표 시험일을 추가하면 가장 가까운 시험을 기준으로 마지막 추가 권장일을 알려 드립니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(upcoming, id: \.self) { day in
                HStack {
                    Text(day)
                        .monospacedDigit()
                    Text(dDayLabel(for: day))
                        .foregroundStyle(.secondary)
                    Button {
                        targetExamDaysRaw = TargetExamDays.removing(day, from: targetExamDaysRaw)
                    } label: {
                        Label("\(day) 시험일 삭제", systemImage: "xmark.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("시험일 삭제")
                }
            }
        }
    }

    private func dDayLabel(for day: String) -> String {
        guard let date = calendar.date(forDayKey: day) else { return "" }
        let remaining = calendar.days(from: .now, to: date)
        return remaining == 0 ? "D-day" : "D-\(remaining)"
    }

    private func load() async {
        guard await PageReloadPolicy.shouldLoad(hasSnapshot: snapshot != nil) else { return }
        do {
            let loaded = try await VocabLibraryReadModel.intakeSchedule(
                targetExamDays: TargetExamDays.decode(targetExamDaysRaw),
                now: .now,
                in: context.container
            )
            guard !Task.isCancelled else { return }
            snapshot = loaded
            loadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            loadError = "추가 일정을 계산하지 못했습니다: \(error.localizedDescription)"
        }
    }
}
