import Foundation

/// 역할 세션 → 채우미 회신 (볼트 `00.0.7 채우미 연동 지침` 4장 형식). 완료 판정은 회신이 아니라 볼트 파일로 한다.
public struct SessionReply: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case completed
        case failed
    }

    public let id: String
    public let outcome: Outcome
    /// 회신에 적힌 기업. 요청한 기업과 대조한다 (`checked`)
    public let company: String?
    public let file: String?
    public let reason: String?
    /// 분석 · 작성에 없는 항목 (ANL-003 보완 안내)
    public let missing: [String]
    /// 지원 검증 회신의 항목별 결과 (`확인:` · `메일 없음:` 줄)
    public let verifications: [VerificationResult]
    /// 채팅 답: 회신의 `답변:` 줄부터 끝(또는 CAREER-DB 블록 앞)까지. 질문 · 후보 요청에 답할 때만 온다
    public let answer: String?
    /// 회신 아래 붙은 `[CAREER-DB 반영 요청]` 블록 (DOC-031). 채우미는 복사 카드로만 보인다
    public let careerDBRequest: String?

    static let header = "[채우미 회신]"
    static let careerMarker = "[CAREER-DB 반영 요청]"

    /// 회신 글을 해석한다. 정해진 머리 줄(`[채우미 회신] id=… 결과=…`)이 없어도 요청 id(`id=…`)가 있으면 회신으로 본다 —
    /// 실제 역할 세션이 `[공고 분석 id=…] …` 같은 설명문으로 회신했다. 이때 `결과=실패`가 없으면 완료로 본다.
    /// id가 없거나 채우미 요청 글 자체면 nil
    public static func parse(_ text: String) -> SessionReply? {
        // 요청 글에는 회신 형식이 들어 있어, 요청을 그대로 돌려받으면 회신으로 오인할 수 있다
        guard !text.contains(requestHeader) else { return nil }
        let lines = text.components(separatedBy: .newlines)
        if let headIndex = lines.firstIndex(where: { $0.contains(header) }),
           let fields = headFields(lines[headIndex]),
           let id = fields["id"], let result = fields["결과"] {
            return reply(id: id, completed: result == "완료", body: lines[(headIndex + 1)...])
        }
        guard let id = looseID(in: text) else { return nil }
        return reply(id: id, completed: !text.contains("결과=실패"), body: lines[...])
    }

    static let requestHeader = "[채우미 요청]"

    /// 요청한 기업과 회신의 기업이 다르면 완료로 보지 않고 실패로 바꾼다. 회신에 기업이 없으면 그대로 둔다 (완료 판정은 볼트 파일로 한다)
    public func checked(expectedCompany: String) -> SessionReply {
        guard let company, CompanyName(company).key != CompanyName(expectedCompany).key else { return self }
        return SessionReply(
            id: id, outcome: .failed, company: company, file: file,
            reason: "요청한 회사(\(expectedCompany))와 회신의 회사(\(company))가 다릅니다",
            missing: missing, verifications: verifications, answer: answer, careerDBRequest: careerDBRequest
        )
    }

    /// 글 안 처음 나오는 `id=<요청 id>`
    private static func looseID(in text: String) -> String? {
        // 앞이 글자가 아닐 때만 (`uuid=…` 안의 `id=`를 잡지 않음)
        let pattern = #"(?<![A-Za-z0-9_])id=[A-Za-z0-9][A-Za-z0-9_-]*"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range].dropFirst(3))
    }

    private static func reply(id: String, completed: Bool, body: ArraySlice<String>) -> SessionReply {
        let careerStart = body.firstIndex { $0.contains(careerMarker) }
        let plain = careerStart.map { body[..<$0] } ?? body
        return SessionReply(
            id: id,
            outcome: completed ? .completed : .failed,
            company: value("회사", in: plain),
            file: value("파일", in: plain),
            reason: value("사유", in: plain),
            missing: value("누락", in: plain).map(splitList) ?? [],
            verifications: verificationLines(plain),
            answer: answerBlock(plain),
            careerDBRequest: careerStart.map {
                body[$0...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        )
    }

    /// `[채우미 회신] id=q1 결과=완료` → ["id": "q1", "결과": "완료"]
    private static func headFields(_ line: String) -> [String: String]? {
        guard let range = line.range(of: header) else { return nil }
        let pairs = line[range.upperBound...].split(separator: " ").compactMap { part -> (String, String)? in
            let pair = part.split(separator: "=", maxSplits: 1)
            return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    private static func value(_ key: String, in lines: ArraySlice<String>) -> String? {
        lines.lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("\(key):") }
            .map { String($0.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces) }
    }

    /// **마지막** `답변:` 줄의 나머지와 그 아래 모든 줄. 비면 nil.
    /// 규칙상 답변은 회신 맨 끝이라, 본문 중간의 "답변:"으로 시작하는 줄은 답으로 잡지 않는다 (리뷰봇 #72)
    private static func answerBlock(_ lines: ArraySlice<String>) -> String? {
        guard let start = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("답변:") })
        else { return nil }
        let first = lines[start].trimmingCharacters(in: .whitespaces).dropFirst(3)
        let text = ([String(first)] + lines[(start + 1)...]).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `확인: 회사 | 2026-11-30 | 공고 주소` · `메일 없음: 회사 | 2026-11-30 | 공고 주소` (주소는 없어도 된다)
    private static func verificationLines(_ lines: ArraySlice<String>) -> [VerificationResult] {
        lines.compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            let found: Bool
            let rest: Substring
            if line.hasPrefix("확인:") {
                found = true
                rest = line.dropFirst(3)
            } else if line.hasPrefix("메일 없음:") {
                found = false
                rest = line.dropFirst(6)
            } else {
                return nil
            }
            let parts = rest.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, !parts[0].isEmpty, let day = CalendarDay(leadingIn: parts[1]) else { return nil }
            let url = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : nil
            return VerificationResult(company: parts[0], submitted: day, url: url, found: found)
        }
    }

    private static func splitList(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
