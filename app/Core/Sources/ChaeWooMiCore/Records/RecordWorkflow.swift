import Foundation

/// 지원 완료 한 건의 카드: (지원 완료 감지 → 5초 카운트다운) 또는 직접 기록 폼 → JOB-ANALYSIS에 기록 요청.
/// **요청을 보내면 끝난다** — 세션 회신 · 12.0 반영은 기다리지 않고 `RecordTracker`가 따로 지켜본다.
/// 연달아 지원해도 앞 지원의 기록을 기다리며 쌓이지 않게 (사용자 요청 2026-11-30: 지원 여부는 빠르게, 검증은 나중에 일괄).
/// 채우미는 12.0을 쓰지 않는다 (HIS-005).
public struct RecordWorkflow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// 지원 완료 화면 감지: 남은 초가 0이 되면 기록 요청, 그 전에 취소하면 기록하지 않음 (HIS-017)
        case countdown(remaining: Int, Submission)
        /// 기록 요청을 보냄. 다음 지원 완료를 바로 시작할 수 있다
        case requested(company: String, submitted: CalendarDay)
        case failed(reason: String)
    }

    public enum Event: Equatable, Sendable {
        /// 지원 완료 화면 감지 (회사가 확정된 공고에서만)
        case detected(Submission)
        /// 1초 지남
        case tick
        case cancel
        /// 폼의 기록 버튼 · 카운트다운 카드의 기록 버튼 (HIS-001 · HIS-002)
        case confirm(Submission, today: CalendarDay)

        /// 이 사건이 기록할 제출 (확인 버튼)
        public var submission: Submission? {
            if case let .confirm(submission, _) = self { return submission }
            return nil
        }
    }

    public enum Effect: Equatable, Sendable {
        /// 기록 요청을 보낸다. 회신은 `RecordTracker`가 이 요청으로 판정한다
        case send(SessionRequest, id: String)
    }

    public static let countdownSeconds = 5

    /// 카운트다운 중인 제출 (시간이 다 되면 이 값으로 기록한다)
    public var countingDown: Submission? {
        if case let .countdown(_, submission) = phase { return submission }
        return nil
    }

    public private(set) var phase: Phase = .idle
    /// 폼 값이 틀려 요청하지 않음 (폼에 표시)
    public private(set) var problem: Submission.Problem?
    private var nextID = 1
    private let idPrefix: String

    public init(idPrefix: String = "rec-" + UUID().uuidString.prefix(6).lowercased()) {
        self.idPrefix = idPrefix
    }

    /// 카운트다운 중에만 바쁘다. 요청을 보낸 뒤에는 다음 지원 완료를 받는다
    public var isBusy: Bool {
        if case .countdown = phase { return true }
        return false
    }

    public mutating func handle(_ event: Event, today: CalendarDay = .today()) -> [Effect] {
        switch event {
        case let .detected(submission):
            guard !isBusy else { return [] }
            problem = nil
            phase = .countdown(remaining: Self.countdownSeconds, submission)
            return []
        case .tick:
            return tick(today: today)
        case .cancel:
            guard case .countdown = phase else { return [] }
            phase = .idle
            return []
        case let .confirm(submission, day):
            return submit(submission, today: day)
        }
    }

    private mutating func tick(today: CalendarDay) -> [Effect] {
        guard case let .countdown(remaining, submission) = phase else { return [] }
        guard remaining <= 1 else {
            phase = .countdown(remaining: remaining - 1, submission)
            return []
        }
        return submit(submission, today: today)
    }

    private mutating func submit(_ submission: Submission, today: CalendarDay) -> [Effect] {
        switch submission.request(today: today) {
        case let .failure(problem):
            self.problem = problem
            if case .countdown = phase { phase = .failed(reason: problem.message) }
            return []
        case let .success(request):
            guard case let .record(company, _, _, day, _) = request else { return [] }
            problem = nil
            let id = "\(idPrefix)-\(nextID)"
            nextID += 1
            phase = .requested(company: company, submitted: day)
            return [.send(request, id: id)]
        }
    }
}
