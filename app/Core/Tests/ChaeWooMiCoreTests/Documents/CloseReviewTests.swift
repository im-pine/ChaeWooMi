import Foundation
import Testing
@testable import ChaeWooMiCore

private func input(_ company: String = "가상전자(주)") -> DocumentWorkflow.Input {
    DocumentWorkflow.Input(
        kind: .resume, company: company, platform: "원티드", url: "u", postingText: "원문", questions: []
    )
}

private func snapshot(draft: Date? = nil) -> DocumentSnapshot {
    DocumentSnapshot(
        analysisDone: true,
        draft: draft.map { _ in URL(fileURLWithPath: "/v/초안.md") }, draftModified: draft,
        pdf: nil, pdfModified: nil
    )
}

/// 초안이 와서 검토 모달이 뜬 상태
private func reviewing() -> DocumentWorkflow {
    var flow = DocumentWorkflow(idPrefix: "t")
    _ = flow.handle(.start(input(), snapshot()))
    _ = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 10))))
    return flow
}

@Suite("검토 모달을 닫으면 문서 잠금을 푼다 (실측: 닫은 뒤 다른 회사 이력서가 막힘)")
struct CloseReviewTests {
    @Test("검토 중 닫으면 바로 잠금을 풀고, 초안 있음 아이콘으로 다시 열 수 있다")
    func closeWhileReviewing() {
        var flow = reviewing()
        #expect(flow.phase == .reviewing)
        #expect(flow.handle(.closeReview) == [.releaseLock])
        #expect(flow.phase == .idle)
        let effects = flow.handle(.reopen(input(), snapshot(draft: Date(timeIntervalSince1970: 10))))
        #expect(effects == [.openReview(URL(fileURLWithPath: "/v/초안.md"))])
        #expect(flow.phase == .reviewing)
    }

    @Test("세션이 수정 중일 때 닫으면 결과가 올 때까지 잡고 있다가, 수정된 초안이 오면 푼다")
    func closeWhileCommandingThenDraft() {
        var flow = reviewing()
        _ = flow.handle(.command("요약을 줄여 주세요", userEdited: false))
        #expect(flow.handle(.closeReview).isEmpty)
        #expect(flow.phase == .commanding(requestID: "t-2"))
        let effects = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 20))))
        #expect(effects == [.releaseLock])
        #expect(flow.phase == .idle)
    }

    @Test("세션이 수정에 실패해도 닫았으면 푼다")
    func closeWhileCommandingThenFailure() throws {
        var flow = reviewing()
        _ = flow.handle(.command("요약을 줄여 주세요", userEdited: false))
        _ = flow.handle(.closeReview)
        let reply = try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=실패\n사유: x"))
        #expect(flow.handle(.reply(reply)) == [.releaseLock])
        #expect(flow.phase == .idle)
    }

    @Test("닫지 않았으면 수정이 끝나도 검토를 이어 간다 (잠금 유지)")
    func keepsReviewingWhenOpen() {
        var flow = reviewing()
        _ = flow.handle(.command("요약을 줄여 주세요", userEdited: false))
        #expect(flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 20)))).isEmpty)
        #expect(flow.phase == .reviewing)
    }

    @Test("모달이 없는 단계(초안 작성 중)에서는 닫기가 아무것도 하지 않는다")
    func ignoredWhileDrafting() {
        var flow = DocumentWorkflow(idPrefix: "t")
        _ = flow.handle(.start(input(), snapshot()))
        #expect(flow.handle(.closeReview).isEmpty)
        #expect(flow.phase == .drafting(requestID: "t-1"))
    }

    @Test("닫아서 풀린 뒤에는 다른 회사의 같은 문서를 시작할 수 있다")
    func otherCompanyCanStart() async {
        let lock = DocumentJobLock()
        let first = DocumentJob(company: "가상전자(주)", kind: .resume)
        let second = DocumentJob(company: "가상물산(주)", kind: .resume)
        #expect(await lock.acquire(first) == .granted)
        #expect(await lock.acquire(second) == .busy(first))
        var flow = reviewing()
        if flow.handle(.closeReview).contains(.releaseLock) { await lock.release(first) }
        #expect(await lock.acquire(second) == .granted)
    }

    @Test("다시 열면 이전 닫힘을 잊는다 (새 검토는 닫을 때까지 유지)")
    func reopenForgetsEarlierClose() {
        var flow = reviewing()
        _ = flow.handle(.command("요약", userEdited: false))
        _ = flow.handle(.closeReview)
        _ = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 20))))
        _ = flow.handle(.reopen(input(), snapshot(draft: Date(timeIntervalSince1970: 20))))
        _ = flow.handle(.command("제목", userEdited: false))
        #expect(flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 30)))).isEmpty)
        #expect(flow.phase == .reviewing)
    }
}

@Suite("한 번에 한 회사만 분석: 다른 회사가 진행 중이면 알린다")
struct AnalysisBlockingTests {
    private let analysisInput = AnalysisWorkflow.Input(
        company: "가상전자(주)", platform: "원티드", url: "u", postingText: "원문"
    )

    @Test("다른 회사 분석이 진행 중이면 그 회사를, 같은 회사(표기 차이 포함) · 쉬는 중이면 nil")
    func blocking() {
        var flow = AnalysisWorkflow(idPrefix: "a")
        #expect(flow.blockingCompany(for: "가상물산") == nil)
        _ = flow.start(analysisInput, analysisDone: false)
        #expect(flow.blockingCompany(for: "가상물산") == "가상전자(주)")
        #expect(flow.blockingCompany(for: "(주)가상전자") == nil)
        flow.filesChanged(analysisDone: true)
        #expect(flow.blockingCompany(for: "가상물산") == nil)
    }

    @Test("카드 회사 대조: 법인 표기 · 공백만 달라야 같은 회사, 빈 이름은 어느 것과도 다르다")
    func sameCompany() {
        #expect(CompanyName.same("(주)가상전자", "가상전자 주식회사"))
        #expect(!CompanyName.same("가상전자", "가상물산"))
        #expect(!CompanyName.same("(주)", "㈜"))
    }
}
