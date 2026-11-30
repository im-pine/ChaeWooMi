import Testing
@testable import ChaeWooMiCore

private func page(_ company: String) -> ApplyComplete {
    ApplyComplete(
        page: JobPage(site: "wanted", url: "https://www.wanted.co.kr/wd/\(company.count)", companies: [company]),
        verified: true
    )
}

private let day = CalendarDay(year: 2026, month: 10, day: 17)!
private let submission = Submission(company: "가상전자", role: "개발자", platform: "원티드", submitted: day)

@Suite("지원 완료 차례 기다리기 (두 곳 순차 지원 실측 버그)")
struct CompletionQueueTests {
    @Test("아무것도 처리하지 않으면 바로 시작한다")
    func startsWhenIdle() {
        var queue = CompletionQueue()
        queue.push(page("가상전자"))
        #expect(queue.next(presenting: false, phase: .idle) == page("가상전자"))
        #expect(queue.next(presenting: false, phase: .idle) == nil)
    }

    @Test("카운트다운 · 기록 중 · 실패 · 교정 폼에서는 뒤 지원을 버리지 않고 기다린다", arguments: [
        RecordWorkflow.Phase.countdown(remaining: 3, submission),
        .recording(requestID: "rec-1", company: "가상전자", submitted: day),
        .failed(reason: "실패"),
        .idle,
    ])
    func waitsWhileBusy(phase: RecordWorkflow.Phase) {
        var queue = CompletionQueue()
        queue.push(page("가상물산"))
        #expect(queue.next(presenting: true, phase: phase) == nil)
        #expect(queue.next(presenting: false, phase: .idle) == page("가상물산"))
    }

    @Test("앞 지원이 기록되면 다음 지원을 먼저 온 순서대로 시작한다")
    func startsNextInOrderAfterRecorded() {
        var queue = CompletionQueue()
        queue.push(page("가상물산"))
        queue.push(page("가상건설사"))
        let recorded = RecordWorkflow.Phase.recorded(company: "가상전자", submitted: day)
        #expect(queue.next(presenting: true, phase: recorded) == page("가상물산"))
        #expect(queue.next(presenting: true, phase: recorded) == page("가상건설사"))
    }
}

@Suite("지원 완료 자동 기록 조건: 그 공고의 완료 화면이고 회사가 확정됐을 때만")
struct AutoRecordTests {
    private let record = ApplicationRecord(
        company: "가상전자(주)", role: "개발", lastSubmitted: day, reapplyFrom: nil, status: "", note: ""
    )
    private func complete(verified: Bool) -> ApplyComplete {
        ApplyComplete(page: JobPage(site: "saramin", url: "u", companies: ["가상전자(주)"]), verified: verified)
    }
    private func lookup(_ names: [String], records: [ApplicationRecord]) -> CompanyLookup {
        .resolve(candidates: names, status: .success(records), today: day)
    }

    @Test("확인됐고 회사가 확정되면 그 회사로 자동 기록한다")
    func verifiedConfirmed() {
        let found = lookup(["가상전자(주)"], records: [record])
        #expect(complete(verified: true).autoRecordCompany(lookup: found) == "가상전자(주)")
    }

    @Test("완료 화면이 그 공고의 것으로 확인되지 않으면 회사가 확정돼도 자동 기록하지 않는다")
    func unverified() {
        let found = lookup(["가상전자(주)"], records: [record])
        #expect(complete(verified: false).autoRecordCompany(lookup: found) == nil)
    }

    @Test("확인됐어도 회사를 확정할 수 없으면 자동 기록하지 않는다")
    func verifiedNotConfirmed() {
        #expect(complete(verified: true).autoRecordCompany(lookup: lookup([], records: [record])) == nil)
    }
}

@Suite("회신의 기업 대조")
struct ReplyCompanyTests {
    private func reply(_ company: String?) -> SessionReply {
        let line = company.map { "회사: \($0)\n" } ?? ""
        return SessionReply.parse("[채우미 회신] id=q 결과=완료\n\(line)파일: a.md")!
    }

    @Test("회신의 기업을 읽는다")
    func parses() {
        #expect(reply("가상전자(주)").company == "가상전자(주)")
    }

    @Test("요청한 기업과 같으면(법인 표기 차이 포함) 그대로 둔다")
    func same() {
        #expect(reply("가상전자(주)").checked(expectedCompany: "(주)가상전자").outcome == .completed)
    }

    @Test("다른 기업이면 완료로 보지 않고 이유와 함께 실패로 바꾼다")
    func different() {
        let checked = reply("가상물산(주)").checked(expectedCompany: "가상전자(주)")
        #expect(checked.outcome == .failed)
        #expect(checked.reason == "요청한 회사(가상전자(주))와 회신의 회사(가상물산(주))가 다릅니다")
    }

    @Test("회신에 기업이 없으면 그대로 둔다")
    func missing() {
        #expect(reply(nil).checked(expectedCompany: "가상전자(주)").outcome == .completed)
    }
}
