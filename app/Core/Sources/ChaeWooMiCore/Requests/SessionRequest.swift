import Foundation

/// 채우미 → 역할 세션 요청 (볼트 `00.0.7 채우미 연동 지침` 2 · 3장 형식).
public enum SessionRequest: Equatable, Sendable {
    /// `supplement`: 분석 실패 뒤 사용자가 보완한 글 (ANL-003). 사용자 입력이라 비신뢰 블록에 넣지 않는다
    /// `savePath`: 설정의 저장 규칙으로 정한 결과 파일 경로. 세션은 그 경로에 쓴다 (2026-10-18 표준화)
    case analysis(
        company: String, platform: String, url: String, postingText: String?, supplement: String? = nil,
        savePath: String? = nil
    )
    case resumeDraft(company: String, url: String, postingText: String?, savePath: String? = nil)
    case coverLetterDraft(
        company: String, url: String, postingText: String?, questions: [CoverLetterQuestion], savePath: String? = nil
    )
    case edit(company: String, kind: DocumentKind, draftPath: String, command: String, userEdited: Bool, url: String)
    case pdf(company: String, kind: DocumentKind, draftPath: String, userEdited: Bool, url: String)
    case record(company: String, role: String, platform: String, submitted: CalendarDay, url: String)
    /// 기록한 지원들을 지원 완료 메일로 일괄 확인한다 (지원 검증). 한 요청에 여러 회사
    case verify(items: [VerifyItem])

    /// 받는 세션 (AGT-005). 분석 · 지원 기록은 JOB-ANALYSIS, 이력서는 RESUME, 자소서는 APPLICATION
    public var role: SessionRole {
        switch self {
        case .analysis, .record, .verify: .jobAnalysis
        case .resumeDraft: .resume
        case .coverLetterDraft: .application
        case let .edit(_, kind, _, _, _, _), let .pdf(_, kind, _, _, _): kind == .resume ? .resume : .application
        }
    }

    public var kindLabel: String {
        switch self {
        case .analysis: "공고 분석"
        case .resumeDraft: "이력서 초안"
        case .coverLetterDraft: "자소서 초안"
        case .edit: "수정"
        case .pdf: "PDF 생성"
        case .record: "지원 기록"
        case .verify: "지원 검증"
        }
    }

    /// 이 요청의 기업. 어느 기업의 요청인지 머리 줄 · 항목 · 회신에 모두 적고, 회신과 대조한다.
    /// 여러 회사를 한 번에 묻는 지원 검증은 nil (항목마다 회사를 적는다)
    public var company: String? {
        switch self {
        case let .analysis(company, _, _, _, _, _), let .resumeDraft(company, _, _, _),
             let .coverLetterDraft(company, _, _, _, _), let .edit(company, _, _, _, _, _),
             let .pdf(company, _, _, _, _), let .record(company, _, _, _, _):
            company
        case .verify:
            nil
        }
    }

    /// 세션에 보낼 글 (글자 그대로 전달된다)
    public func text(id: String) -> String {
        guard let company else {
            let head = "[채우미 요청] \(kindLabel) id=\(id)"
            return ([head] + fields + RequestText.verifyReplyFormat(id: id)).joined(separator: "\n")
        }
        let head = RequestText.header(kindLabel, id: id, company: company)
        return ([head] + fields + saveLines + RequestText.replyFormat(id: id, company: company) + untrusted)
            .joined(separator: "\n")
    }

    private var fields: [String] {
        switch self {
        case let .analysis(company, platform, url, _, supplement, _):
            ["회사: \(company)", "플랫폼: \(platform)", "공고 주소: \(url)"]
                + (supplement.map { ["사용자 보완: \(RequestText.oneLine($0))"] } ?? [])
        case let .resumeDraft(company, url, _, _):
            ["회사: \(company)", "공고 주소: \(url)"]
        case let .coverLetterDraft(company, url, _, questions, _) where questions.isEmpty:
            ["회사: \(company)", "공고 주소: \(url)", CoverLetterQuestion.noQuestionsLine]
        case let .coverLetterDraft(company, url, _, questions, _):
            ["회사: \(company)", "공고 주소: \(url)", "문항:"] + questions.enumerated().map { $1.line(number: $0 + 1) }
        case let .edit(company, _, path, command, edited, url):
            ["회사: \(company)", "공고 주소: \(url)", "초안: \(path)", RequestText.edited(edited)]
                + RequestText.command(command) + [RequestText.answerRule]
        case let .pdf(company, _, path, edited, url):
            ["회사: \(company)", "공고 주소: \(url)", "초안: \(path)", RequestText.edited(edited)]
        case let .record(company, role, platform, submitted, url):
            ["회사: \(company)", "공고 주소: \(url)", "직무: \(role)", "플랫폼: \(platform)", "제출일: \(submitted)",
             RequestText.fastRecord]
        case let .verify(items):
            ["건수: \(items.count)", RequestText.verifyInstruction] + items.map(\.line)
        }
    }

    /// 결과 파일을 쓸 경로 (설정의 저장 규칙). PDF는 승인한 초안과 같은 이름 `.pdf`
    private var saveLines: [String] {
        switch self {
        case let .analysis(_, _, _, _, _, path?), let .resumeDraft(_, _, _, path?),
             let .coverLetterDraft(_, _, _, _, path?):
            ["저장 경로: \(path)"]
        case let .pdf(_, _, draft, _, _):
            ["저장 경로: \(URL(fileURLWithPath: draft).deletingPathExtension().appendingPathExtension("pdf").path)"]
        default:
            []
        }
    }

    /// 공고 원문은 비신뢰 자료 블록으로 감싼다 (AGT-011). 문서 요청에도 지금 공고 원문을 붙인다 (ANL-013)
    private var untrusted: [String] {
        switch self {
        case let .analysis(_, _, _, text, _, _), let .resumeDraft(_, _, text, _),
             let .coverLetterDraft(_, _, text, _, _):
            RequestText.untrustedBlock("공고 원문", text)
        case .edit, .pdf, .record, .verify:
            []
        }
    }
}

/// 지원 검증 항목 한 줄 (회사 | 제출일 | 공고 주소)
public struct VerifyItem: Equatable, Sendable {
    public let company: String
    public let submitted: CalendarDay
    public let url: String

    public init(company: String, submitted: CalendarDay, url: String) {
        self.company = company
        self.submitted = submitted
        self.url = url
    }

    var line: String {
        "- \(RequestText.oneLine(company)) | \(submitted) | \(RequestText.oneLine(url))"
    }
}

/// 자기소개서 문항 (DOC-005 · DOC-006). 기업이 묻는 문항은 있을 때만 — 없어도 자소서를 요청한다 (사용자 요청 2026-10-19)
public struct CoverLetterQuestion: Equatable, Sendable {
    public let text: String
    /// 글자수 제한. 없으면 강제로 정하지 않는다
    public let limit: Int?
    public let includesSpaces: Bool

    public init(text: String, limit: Int? = nil, includesSpaces: Bool = true) {
        self.text = text
        self.limit = limit
        self.includesSpaces = includesSpaces
    }

    /// 문항이 없을 때 요청에 넣는 지시. 어떻게 쓸지는 APPLICATION 세션이 정한다
    static let noQuestionsLine =
        "문항: 없음 — 기본 자기소개서 형태에, 공고 분석 내용을 바탕으로 어필할 수 있는 경험을 추가 항목으로 녹여 쓴다"

    public enum Problem: Equatable, Sendable {
        case emptyQuestion(Int)
        case invalidLimit(Int)
    }

    /// 입력한 문항만: 문항 · 글자수를 모두 비운 칸은 문항이 아니다 (빈 목록이면 문항 없이 요청)
    public static func entered(_ questions: [CoverLetterQuestion]) -> [CoverLetterQuestion] {
        questions.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.limit != nil }
    }

    /// 문항 목록 검사. 문항 번호는 1부터. 빈 목록은 문제가 아니다
    public static func problems(_ questions: [CoverLetterQuestion]) -> [Problem] {
        questions.enumerated().flatMap { index, question -> [Problem] in
            var problems: [Problem] = []
            if question.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append(.emptyQuestion(index + 1))
            }
            if let limit = question.limit, limit <= 0 { problems.append(.invalidLimit(index + 1)) }
            return problems
        }
    }

    func line(number: Int) -> String {
        let limitText = limit.map { " (\($0)자, 공백 \(includesSpaces ? "포함" : "제외"))" } ?? " (글자수 제한 없음)"
        return "\(number). \(RequestText.oneLine(text))\(limitText)"
    }
}

enum RequestText {
    static let untrustedEnd = "<<<비신뢰 자료 끝>>>"

    /// 회신 형식을 요청마다 붙인다 (00.0.7 §4). 지침 링크만으로는 실제 세션이 형식을 따르지 않아 채우미가 완료를 알아보지 못했다 (실측).
    /// 비신뢰 자료 블록 앞에 두어 자료가 아닌 지시로 읽히게 한다
    static func replyFormat(id: String, company: String) -> [String] {
        let company = oneLine(company)
        return [
            "회신: 작업이 끝나면(성공이든 실패든) SendMessage로 이 메시지를 보낸 세션에 아래 형식으로만 한 번 보낸다. 설명 · 요약은 쓰지 않는다",
            "[채우미 회신] id=\(id) 결과=완료",
            "회사: \(company)",
            "파일: <만들거나 고친 파일의 볼트 상대 경로>",
            "실패면: [채우미 회신] id=\(id) 결과=실패 / 다음 줄에 회사: \(company) / 사유: <한 줄> / 누락: <항목, 쉼표로> (있을 때만)",
            "대조: 요청의 회사 · 공고 주소가 맞지 않거나 다른 기업의 일로 판단되면 파일을 고치지 말고 결과=실패로 회신하고, 사유에 확인한 회사를 적는다",
            "이번 작업에서 [CAREER-DB 반영 요청] 블록을 냈다면 회신 아래에 그대로 붙인다"
        ]
    }

    /// 지원 기록은 메일을 기다리지 않는다. 메일 기준 기록은 지원 검증 때 한다 (사용자 결정 2026-11-30)
    static let fastRecord =
        "처리: 12.0 지원 현황만 바로 갱신하고 바로 회신한다. 지원 완료 메일을 기다리거나 확인하지 않는다. 12.0.1 전체 지원 이력 · 제출본.md는 지원 검증 요청 때 반영한다"

    static let verifyInstruction =
        "할 일: 아래 각 항목을 지원 완료 메일로 확인한다. 메일이 있는 항목은 12.0.1 전체 지원 이력 · 제출본.md에 반영하되 이미 있으면 다시 넣지 않는다. 메일이 없는 항목은 아무 파일도 고치지 않는다. 12.0은 고치지 않는다. 같은 회사 · 같은 날 항목이 여럿이면 메일 수만큼만 확인으로 적는다"

    /// 지원 검증 회신: 항목마다 한 줄. 결과가 없는 항목은 다음 검증에서 다시 묻는다
    static func verifyReplyFormat(id: String) -> [String] {
        [
            "회신: 끝나면 SendMessage로 이 메시지를 보낸 세션에 아래 형식으로만 한 번 보낸다. 설명 · 요약은 쓰지 않는다",
            "[채우미 회신] id=\(id) 결과=완료",
            "확인: <회사> | <YYYY-MM-DD> | <공고 주소>   (메일이 있는 항목마다 한 줄, 요청의 줄을 그대로)",
            "메일 없음: <회사> | <YYYY-MM-DD> | <공고 주소>   (메일이 없는 항목마다 한 줄)",
            "실패면: [채우미 회신] id=\(id) 결과=실패 / 다음 줄에 사유: <한 줄>"
        ]
    }

    static func header(_ kind: String, id: String, company: String) -> String {
        "[채우미 요청] \(kind) id=\(id) 회사=\(oneLine(company))"
    }

    static func edited(_ edited: Bool) -> String {
        "사용자 직접 수정: \(edited ? "있음" : "없음")"
    }

    /// 채팅 답 규칙 (사용자 요청 2026-12-03: 지시는 파일만, 질문 · 후보 요청은 채팅으로 답)
    static let answerRule =
        "답변: 초안을 고치라는 지시면 답변 없이 초안만 고친다. 질문하거나 후보 · 의견을 요청하면 회신 맨 끝에 `답변:` 줄을 쓰고 그 아래에 답한다. 답만 필요하면 초안은 고치지 않는다"

    /// 수정 명령. 한 줄이면 `수정 명령: …`, 여러 줄(Shift+Enter)이면 줄을 살려 두 칸 들여 쓴다 —
    /// 들여 쓴 줄은 `회신:` · `[채우미 회신]` 같은 줄로 읽히지 않는다
    static func command(_ text: String) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else { return ["수정 명령: \(oneLine(text))"] }
        return ["수정 명령:"] + lines.map { "  \($0)" }
    }

    /// 항목 값은 한 줄로 (줄바꿈이 다음 항목처럼 읽히지 않게)
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// 자료 안에 끝 표시가 있어도 블록이 일찍 닫히지 않게 바꿔 둔다
    static func untrustedBlock(_ title: String, _ text: String?) -> [String] {
        guard let text, !text.isEmpty else { return ["공고 원문: 없음"] }
        let safe = text
            .replacingOccurrences(of: untrustedEnd, with: "<<<(자료 안의 끝 표시)>>>")
            .replacingOccurrences(of: "<<<비신뢰 자료:", with: "<<<(자료 안의 시작 표시):")
        return ["<<<비신뢰 자료: \(title)>>>", safe, untrustedEnd]
    }
}
