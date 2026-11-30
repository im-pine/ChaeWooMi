import Foundation

/// 입력한 회사명을 공고 글에서 찾아 법인 표기까지 맞춘 이름을 돌려준다. 사용자가 `(주)`를 빼고 입력해도 12.0과 같은 표기로 쓴다.
public enum CompanyNameFinder {
    private static let marks = #"\(주\)|㈜|주식회사|\(유\)|㈲|유한회사"#

    /// 공고 글에 있는 법인 표기 이름들 (공백만 다르면 하나). 없으면 빈 배열
    public static func legalNames(for name: String, in text: String) -> [String] {
        let key = CompanyName(name).key
        guard !key.isEmpty else { return [] }
        let body = key.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s*"#)
        // 앞뒤에 글자가 이어지면 다른 회사다 (`가상전자서비스(주)`는 `가상전자`가 아니다)
        let pattern = #"(?:(?:\#(marks))\s*\#(body)(?![\p{L}\p{N}]))|(?:(?<![\p{L}\p{N}])\#(body)\s*(?:\#(marks)))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        return regex.matches(in: text, range: range).compactMap { match in
            guard let found = Range(match.range, in: text) else { return nil }
            let name = String(text[found])
            let compact = name.filter { !$0.isWhitespace }
            return seen.insert(compact).inserted ? name : nil
        }
    }
}
