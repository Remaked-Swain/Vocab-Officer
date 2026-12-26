---
paths:
  - "Vocab/Domain/IntakeSchedulePolicy.swift"
  - "Vocab/Application/IntakeScheduleReadModel.swift"
  - "Vocab/Presentation/IntakeSchedulePanel.swift"
  - "VocabTests/Domain/IntakeSchedulePolicyTests.swift"
---

# Intake Schedule Advice

`IntakeSchedulePolicy` is pure. The advice shows on the macOS intake page only
and never blocks registration.

- Interval = ⌈last intake day's words × 5 ÷ recent daily questions⌉ (≥ 1 day;
  questions = words per completed session summed over up to 7 days, none
  stamped after now).
- The nearest target exam day on or after today sets the final intake day at
  D-21. Intake is advised closed only after that day; before it, a
  recommended day past it marks the batch added by then as the last.
- Backlog: the Review sessions that answer every due maintenance check are
  counted by replaying `reviewReservedQuestions` (at most; at least
  ⌈due ÷ ceiling⌉ when spare slots fill to the ceiling, shown as a range). It
  is a backlog when the most sessions take more than 2 days at the recent
  daily session pace (more than 20 due without a pace). A backlog shows that
  session range and pushes the recommended day to at least today + those days.
- Maintenance intervals and the mastery bar are never relaxed to make room
  for intake: a false mastery retires a word irreversibly before the exam,
  while a strict one costs a check or two (#67).
- Target exam days live in this Mac's defaults (`TargetExamDays`), not
  SwiftData/CloudKit, because only the macOS intake page reads them; past
  days drop on the next add.
- Inputs come from bounded fetches (`IntakeScheduleReadModel.swift`, kept
  out of the iOS target list).
