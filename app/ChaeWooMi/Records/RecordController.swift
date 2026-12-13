import ChaeWooMiCore
import Foundation
import Observation

/// 지원 기록을 진행한다. 판단은 Core `RecordWorkflow`(카드) · `RecordTracker`(회신)가 하고,
/// 여기서는 1초 타이머 · 세션 요청 · 12.0 재조회를 실행한다. 채우미는 12.0을 쓰지 않는다 (HIS-005).
/// 기록 요청을 보내면 카드는 바로 다음 지원 완료로 넘어간다. 실패한 기록은 나중에 고쳐 쓰는 카드로 다시 보인다
@MainActor
@Observable
final class RecordController {
    private(set) var workflow = RecordWorkflow()
    /// 지원 완료 카드를 띄움 (감지 · 직접 기록의 진행 · 결과)
    private(set) var presenting = false
    /// 카드에서 고쳐 쓸 폼 (회사를 확정하지 못했거나 실패했을 때)
    private(set) var form: Submission?
    /// 세션 꺼짐 등으로 보내지 못한 이유 (AGT-004)
    private(set) var notice: String?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let sessions: SessionHub
    @ObservationIgnored private let cards: CardStore
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// 마지막으로 기록하려던 값 (실패 뒤 고쳐 쓰기)
    @ObservationIgnored private var last: Submission?
    @ObservationIgnored private var completions = CompletionQueue()
    /// 회신을 기다리는 기록 요청들 (여러 건이 함께 기다린다)
    @ObservationIgnored private var tracker = RecordTracker()
    /// 실패해 고쳐 써야 할 기록 (카드가 비면 차례로 보인다)
    @ObservationIgnored private var failures: [(Submission, String)] = []
    @ObservationIgnored private let applications: ApplicationsStore
    /// 회신을 기다리는 기록의 폼 값 (실패하면 그 값으로 고쳐 쓰는 폼을 연다)
    @ObservationIgnored private var submissions: [String: Submission] = [:]
    @ObservationIgnored private var overdueTimer: Task<Void, Never>?

    init(settings: AppSettings, sessions: SessionHub, cards: CardStore, applications: ApplicationsStore) {
        self.settings = settings
        self.sessions = sessions
        self.cards = cards
        self.applications = applications
    }

    // MARK: - 시작

    /// 지원 완료 화면 감지 (HIS-017). 앞 지원을 처리하는 중이면 차례를 기다린다 (버리면 그 지원이 기록되지 않는다)
    func detected(_ complete: ApplyComplete) {
        completions.push(complete)
        startNextCompletion()
    }

    private func startNextCompletion() {
        if let complete = completions.next(presenting: presenting, phase: workflow.phase) { start(complete) }
    }

    /// 완료 화면이 그 공고의 것으로 확인되고 회사가 확정되면 5초 카운트다운, 아니면 사람이 폼에서 확인한 뒤 기록 (HIS-002)
    private func start(_ complete: ApplyComplete) {
        let page = complete.page
        notice = nil
        presenting = true
        var submission = Submission(
            company: page.companies.first ?? "", role: Submission.role(fromTitle: page.title),
            platform: platformLabel(page.site), submitted: .today(), url: page.url
        )
        // 외부 사이트 완료 신호에는 회사가 없을 수 있다. 같은 사이트 카드에서 사용자가 확정한 회사를 폼에 넣는다
        if page.companies.isEmpty, page.isExternal, cards.model.page?.site == page.site {
            submission.company = cards.confirmedCompany ?? ""
        }
        last = submission
        // 이 공고에서 회사를 골랐으면(선택 창 · 직접 입력) 그 회사로 기록한다
        let confirmed = cards.model.confirmedCompany(forPosting: page.url)
        if let confirmed { submission.company = confirmed }
        if let company = complete.autoRecordCompany(lookup: cards.lookup(page.companies), confirmed: confirmed) {
            submission.company = company
            last = submission
            form = nil
            run(.detected(submission))
            startTimer()
        } else {
            workflow = RecordWorkflow()
            form = submission
        }
    }

    /// 외부 사이트 상세의 지원 완료 버튼: 사용자가 직접 눌렀으니 바로 5초 카운트다운 (자동 감지를 놓친 경우)
    func completeManually(company: String) {
        guard !presenting else { return }
        notice = nil
        presenting = true
        let submission = draft(company: company)
        last = submission
        form = nil
        run(.detected(submission))
        startTimer()
    }

    /// 상세보기의 지원 완료 기록 폼 초기값 (HIS-001 · HIS-003)
    func draft(company: String) -> Submission {
        let page = cards.model.page
        return Submission(
            company: company, role: Submission.role(fromTitle: page?.title),
            platform: page.map { platformLabel($0.site) } ?? "", submitted: .today(), url: page?.url ?? ""
        )
    }

    func confirm(_ submission: Submission) {
        notice = nil
        last = submission
        let wasPresenting = presenting
        // 요청을 보내면 run 안에서 다음 지원 완료 카드가 바로 뜰 수 있다. 카드 상태는 run 전에 정한다
        form = nil
        presenting = true
        run(.confirm(submission, today: .today()))
        // 폼 값이 틀리면 그 폼에 문제를 보인다 (상세 폼에서 눌렀으면 카드를 띄우지 않는다)
        if workflow.problem != nil {
            presenting = wasPresenting
            if wasPresenting { form = submission }
        }
    }

    /// 카운트다운 안의 취소: 기록하지 않는다
    func cancel() {
        run(.cancel)
        dismiss()
    }

    /// 카운트다운 카드의 기록 버튼: 기다리지 않고 바로
    func recordNow() {
        guard case let .countdown(_, submission) = workflow.phase else { return }
        confirm(submission)
    }

    /// 실패 뒤 고쳐서 다시
    func edit() {
        form = last ?? draft(company: cards.confirmedCompany ?? "")
    }

    func dismiss() {
        timer?.cancel()
        presenting = false
        form = nil
        notice = nil
        if !workflow.isBusy { workflow = RecordWorkflow() }
        startNextCompletion()
        showNextFailure()
    }

    // MARK: - 바깥 신호

    func received(_ reply: SessionReply) {
        // 회신이 FSEvents보다 먼저 올 수 있어 12.0을 다시 읽고 판정한다 (HIS-013)
        cards.reloadVault()
        if let outcome = tracker.replied(reply, records: records) { handle(outcome) }
    }

    /// 12.0이 바뀜 (CardStore가 다시 읽은 뒤): 회신을 빠뜨렸어도 반영된 기록은 끝낸다
    func filesChanged() {
        for outcome in tracker.filesChanged(records: records) { handle(outcome) }
    }

    /// 1분마다: 회신도 12.0 반영도 없이 오래된 기록을 실패로 알린다
    func startOverdueCheck() {
        overdueTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                cards.reloadVault()
                filesChanged()
                for outcome in tracker.overdue() { handle(outcome) }
            }
        }
    }

    // MARK: - 내부

    private func handle(_ outcome: RecordTracker.Outcome) {
        switch outcome {
        case let .recorded(sent):
            submissions[sent.id] = nil
            applications.recorded(id: sent.id, company: sent.company, submitted: sent.submitted, url: sent.url)
        case let .failed(sent, reason):
            applications.recordFailed(id: sent.id)
            failures.append((submissions.removeValue(forKey: sent.id) ?? draft(company: sent.company), reason))
            showNextFailure()
        }
    }

    /// 카드가 비어 있으면 실패한 기록을 고쳐 쓰는 폼으로 보인다
    private func showNextFailure() {
        guard !presenting, !failures.isEmpty else { return }
        let (submission, reason) = failures.removeFirst()
        presenting = true
        workflow = RecordWorkflow()
        last = submission
        form = submission
        notice = "\(submission.company) 기록 실패: \(reason)"
    }

    private var records: [ApplicationRecord] {
        cards.loaded?.result.records ?? []
    }

    private func run(_ event: RecordWorkflow.Event) {
        let submitting = event.submission ?? workflow.countingDown
        for case let .send(request, id) in workflow.handle(event) {
            tracker.sent(id: id, request)
            if case let .record(company, _, _, day, url) = request {
                applications.requested(id: id, company: company, submitted: day, url: url)
            }
            // 실패하면 사용자가 고쳐 쓸 수 있게 폼 값을 둔다
            if let submitting { submissions[id] = submitting }
            send(request, id: id)
        }
        if !isCountingDown { timer?.cancel() }
        startNextCompletion()
        closeAfterRequest()
    }

    /// 기록 요청을 보낸 카드는 잠깐 "요청함"을 보이고 닫는다 (다음 지원 완료가 오면 그 카드로 바로 바뀐다)
    private func closeAfterRequest() {
        guard case .requested = workflow.phase else { return }
        let shown = workflow
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, presenting, form == nil, workflow == shown else { return }
            dismiss()
        }
    }

    private var isCountingDown: Bool {
        if case .countdown = workflow.phase { return true }
        return false
    }

    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, isCountingDown else { return }
                run(.tick)
            }
        }
    }

    private func send(_ request: SessionRequest, id: String) {
        let roster = settings.sessionRoster
        Task {
            guard let refusal = await sessions.send(request, id: id, roster: roster) else { return }
            if let outcome = tracker.refused(id: id, reason: refusal) { handle(outcome) }
        }
    }

    private func platformLabel(_ site: String) -> String {
        SiteConfig.defaultConfig.sites.first { $0.id == site }?.label ?? site
    }
}
