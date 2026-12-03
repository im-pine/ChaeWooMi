import Foundation
import Testing
@testable import ChaeWooMiCore

private func input() -> DocumentWorkflow.Input {
    DocumentWorkflow.Input(
        kind: .resume, company: "가상전자(주)", platform: "원티드", url: "u", postingText: "원문", questions: []
    )
}

private func snapshot(draft: Date) -> DocumentSnapshot {
    DocumentSnapshot(
        analysisDone: true, draft: URL(fileURLWithPath: "/v/초안.md"), draftModified: draft, pdf: nil, pdfModified: nil
    )
}

/// 초안이 와서 검토 중이고, 수정 명령을 하나 보낸 상태 (명령 id t-2)
private func commanding(_ text: String) -> DocumentWorkflow {
    var flow = DocumentWorkflow(idPrefix: "t")
    _ = flow.handle(.start(input(), DocumentSnapshot(
        analysisDone: true, draft: nil, draftModified: nil, pdf: nil, pdfModified: nil
    )))
    _ = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 10))))
    _ = flow.handle(.command(text, userEdited: false))
    return flow
}

@Suite("검토 모달 채팅: 질문 · 후보 요청에는 세션이 채팅으로 답한다 (사용자 요청 2026-12-03)")
struct ReviewChatAnswerTests {
    @Test("회신의 답변: 줄부터 끝까지를 여러 줄 그대로 읽고, CAREER-DB 블록은 빼고, 없으면 nil")
    func parsesAnswer() throws {
        let reply = try #require(SessionReply.parse("""
        [채우미 회신] id=t-2 결과=완료
        회사: 가상전자(주)
        파일: 초안.md
        답변: 후보 세 가지입니다
        1. 사용자 경험을 숫자로 증명하는 개발자
        2. 디자인 시스템을 만든 개발자
        [CAREER-DB 반영 요청]
        내용
        """))
        #expect(reply.answer == "후보 세 가지입니다\n1. 사용자 경험을 숫자로 증명하는 개발자\n2. 디자인 시스템을 만든 개발자")
        #expect(reply.careerDBRequest?.hasPrefix("[CAREER-DB 반영 요청]") == true)
        let plain = try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=완료\n파일: 초안.md"))
        #expect(plain.answer == nil)
    }

    @Test("답변: 줄이 여럿이면 마지막 것부터 답으로 본다 (리뷰봇 #72)")
    func lastAnswerLine() throws {
        let reply = try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=완료\n답변: 앞 줄\n중간\n답변: 진짜 답"))
        #expect(reply.answer == "진짜 답")
    }

    @Test("답만 온 명령은 초안이 그대로여도 실패가 아니라 완료이고, 답이 그 명령에 붙는다")
    func answerWithoutDraftChange() throws {
        var flow = commanding("요약 제목 후보를 세 개 보내 줘")
        _ = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 10))))
        let reply = try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=완료\n회사: 가상전자(주)\n답변: 1. 가 2. 나 3. 다"))
        _ = flow.handle(.reply(reply))
        #expect(flow.phase == .reviewing)
        #expect(flow.commands.map(\.status) == [.completed])
        #expect(flow.commands.first?.answer == "1. 가 2. 나 3. 다")
    }

    @Test("초안 변경이 회신보다 먼저 와서 명령이 끝났어도, 뒤에 온 답은 그 명령에 붙는다")
    func lateAnswer() throws {
        var flow = commanding("경력 요약을 고치고 무엇을 바꿨는지 알려 줘")
        _ = flow.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 20))))
        #expect(flow.commands.map(\.status) == [.completed])
        let reply = try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=완료\n파일: 초안.md\n답변: 첫 문장을 줄였습니다"))
        _ = flow.handle(.reply(reply))
        #expect(flow.commands.first?.answer == "첫 문장을 줄였습니다")
    }

    @Test("지시만 이행한 명령은 지금처럼 답 없이 완료, 답도 변경도 없으면 지금처럼 실패")
    func instructionOnly() throws {
        var changed = commanding("요약을 줄여 줘")
        _ = changed.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 20))))
        #expect(changed.commands.first?.answer == nil)
        var unchanged = commanding("요약을 줄여 줘")
        _ = unchanged.handle(.files(snapshot(draft: Date(timeIntervalSince1970: 10))))
        _ = unchanged.handle(.reply(try #require(SessionReply.parse("[채우미 회신] id=t-2 결과=완료\n파일: 초안.md"))))
        #expect(unchanged.commands.map(\.status) == [.failed("세션은 완료라고 했지만 초안이 바뀌지 않았습니다")])
    }

    @Test("수정 요청 글에 지시 · 질문을 구분하는 답변 규칙이 있다")
    func requestRule() {
        let text = SessionRequest.edit(
            company: "가상전자(주)", kind: .resume, draftPath: "p", command: "후보 보내 줘", userEdited: false, url: "u"
        ).text(id: "q")
        #expect(text.contains("초안을 고치라는 지시면 답변 없이 초안만 고친다"))
        #expect(text.contains("회신 맨 끝에 `답변:` 줄을 쓰고 그 아래에 답한다"))
    }
}
