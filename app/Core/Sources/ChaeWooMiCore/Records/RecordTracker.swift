import Foundation

/// 보낸 지원 기록 요청들을 요청 id별로 지켜본다. 여러 건이 동시에 기다려도 섞이지 않는다.
/// 성공은 다시 읽은 12.0에 그 회사 · 날짜가 보일 때만이다 (HIS-013). 회신보다 12.0 변경이 먼저 와도 된다.
/// 회신도 12.0 반영도 없이 `overdueAfter`가 지나면 실패로 알린다 (조용히 사라지지 않게).
public struct RecordTracker: Equatable, Sendable {
    public struct Sent: Equatable, Sendable {
        public let id: String
        public let company: String
        public let submitted: CalendarDay
        public let url: String
        public let sentAt: Date
    }

    public enum Outcome: Equatable, Sendable {
        /// 12.0에 반영됨 → 검증 대기 목록에 넣는다
        case recorded(Sent)
        /// 세션 실패 · 12.0에 없음 · 보내지 못함 · 회신 없음 → 사용자가 고쳐서 다시 기록한다
        case failed(Sent, reason: String)
    }

    public static let overdueAfter: TimeInterval = 10 * 60

    private var pending: [String: Sent] = [:]

    public init() {}

    public var waiting: Int { pending.count }

    /// 기록 요청을 보냄 (워크플로가 만든 그 요청 그대로)
    public mutating func sent(id: String, _ request: SessionRequest, at now: Date = Date()) {
        guard case let .record(company, _, _, day, url) = request else { return }
        pending[id] = Sent(id: id, company: company, submitted: day, url: url, sentAt: now)
    }

    /// 세션 회신. 회신 전에 다시 읽은 12.0을 함께 넣는다. 이 추적기의 요청이 아니면 nil
    public mutating func replied(_ reply: SessionReply, records: [ApplicationRecord]) -> Outcome? {
        guard let sent = pending.removeValue(forKey: reply.id) else { return nil }
        if reply.outcome == .failed { return .failed(sent, reason: reply.reason ?? "세션이 기록하지 못했습니다") }
        return Self.isRecorded(sent, in: records)
            ? .recorded(sent)
            : .failed(sent, reason: "세션은 완료라고 했지만 12.0에서 기록을 찾지 못했습니다")
    }

    /// 12.0이 바뀜: 회신이 아직 없어도 반영된 기록은 끝낸다 (세션이 회신을 빠뜨린 경우)
    public mutating func filesChanged(records: [ApplicationRecord]) -> [Outcome] {
        let done = pending.values.filter { Self.isRecorded($0, in: records) }.sorted { $0.id < $1.id }
        for sent in done { pending[sent.id] = nil }
        return done.map { .recorded($0) }
    }

    /// 회신도 12.0 반영도 없이 오래됨 → 실패로 알린다
    public mutating func overdue(now: Date = Date()) -> [Outcome] {
        let late = pending.values.filter { now.timeIntervalSince($0.sentAt) >= Self.overdueAfter }
            .sorted { $0.id < $1.id }
        for sent in late { pending[sent.id] = nil }
        return late.map { .failed($0, reason: "10분 넘게 회신이 없고 12.0에도 기록이 없습니다") }
    }

    /// 보내지 못함 (세션 꺼짐 등)
    public mutating func refused(id: String, reason: String) -> Outcome? {
        pending.removeValue(forKey: id).map { .failed($0, reason: reason) }
    }

    /// 회사 행의 최근 제출일이 그 날이거나, 더 최근 지원이 있어 비고에 그 날이 남았으면 반영된 것
    public static func isRecorded(company: String, submitted: CalendarDay, in rows: [ApplicationRecord]) -> Bool {
        guard case let .matched(_, matched) = CompanyMatcher.match(candidates: [company], records: rows) else {
            return false
        }
        return matched.contains { $0.lastSubmitted == submitted || $0.note.contains(submitted.description) }
    }

    static func isRecorded(_ sent: Sent, in rows: [ApplicationRecord]) -> Bool {
        isRecorded(company: sent.company, submitted: sent.submitted, in: rows)
    }
}
