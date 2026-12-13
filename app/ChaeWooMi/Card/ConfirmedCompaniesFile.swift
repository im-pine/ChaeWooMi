import Foundation
import os

/// 공고 주소별로 사용자가 확정한 회사 (회사 선택 창 · 직접 입력). 앱 전용 파일, 볼트 아님.
/// 외부 사이트 공고로 돌아오거나 앱을 다시 켜도 같은 공고는 다시 묻지 않게 둔다
enum ConfirmedCompaniesFile {
    private static let log = Logger(subsystem: "com.impine.chaewoomi", category: "confirmed-companies")

    /// 저장 모양: 오래된 것부터 (공고 주소, 회사)
    private struct Entry: Codable {
        let posting: String
        let company: String
    }

    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ChaeWooMi/confirmed-companies.json")
    }

    /// 파일이 없으면 빈 목록. 읽지 못하면 기록을 남기고 빈 목록으로 시작한다 (다시 고르면 다시 저장된다)
    static func load() -> [(posting: String, company: String)] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
            return entries.map { ($0.posting, $0.company) }
        } catch {
            log.error("확정 회사 파일을 읽지 못함: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    static func save(_ companies: [(posting: String, company: String)]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(companies.map { Entry(posting: $0.posting, company: $0.company) })
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            log.error("확정 회사 파일을 저장하지 못함: \(error.localizedDescription, privacy: .public)")
        }
    }
}
