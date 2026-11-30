import Foundation

/// 기록한 지원과 검증 상태 (앱 전용 파일 `~/Library/Application Support/ChaeWooMi/applications.json`, 볼트 아님).
/// 지원 여부는 기록할 때 12.0에 바로 들어가고(재지원 판단은 12.0으로 한다), 검증은 나중에 일괄로 한다.
/// 검증은 "지원하지 않았는데 지원으로 기록된" 경우를 걸러내는 것이 목적이다 (사용자 결정 2026-11-30).
/// 기록 요청을 보낸 순간부터 남겨, 앱을 다시 켜도 회신을 기다리던 기록을 잃지 않는다.
public struct ApplicationLedger: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// 기록 요청을 보냄, 12.0 반영 전
        case requested
        /// 12.0에 기록됨, 아직 검증 전
        case pending
        /// 지원 완료 메일로 확인됨
        case confirmed
        /// 메일이 없음 → 미지원일 수 있다 (재시작 때 알린다)
        case notFound
        /// 앱을 다시 켰을 때 12.0에 없음 → 기록되지 않았다 (재시작 때 알린다)
        case recordFailed
    }

    public struct Entry: Codable, Hashable, Sendable {
        /// 기록 요청 id (요청 전에 직접 넣은 항목은 nil)
        public var requestID: String?
        public let company: String
        /// `YYYY-MM-DD`
        public let submitted: String
        public let url: String
        public var state: State
        /// 재시작 모달에서 사용자가 확인함
        public var acknowledged: Bool

        public var day: CalendarDay? { CalendarDay(leadingIn: submitted) }
    }

    public private(set) var entries: [Entry] = []
    /// 마지막으로 검증을 요청한 때. 결과를 빠뜨린 항목 때문에 같은 요청을 계속 보내지 않게 간격을 둔다
    public private(set) var lastVerificationAt: Date?

    public init(entries: [Entry] = [], lastVerificationAt: Date? = nil) {
        self.entries = entries
        self.lastVerificationAt = lastVerificationAt
    }

    /// 검증을 시작하는 조건 (사용자 결정 2026-11-30): 검증 전이 30건 이상, 또는 마지막 지원일에서 3일 이상 지남
    public static let batchSize = 30
    public static let idleDays = 3
    /// 검증 요청 사이 최소 간격
    public static let verificationInterval: TimeInterval = 24 * 60 * 60

    public var pending: [Entry] { entries.filter { $0.state == .pending } }

    /// 재시작 때 보일 항목: 메일이 없거나 기록되지 않았고, 아직 확인하지 않음
    public var needsAttention: [Entry] {
        entries.filter { ($0.state == .notFound || $0.state == .recordFailed) && !$0.acknowledged }
    }

    /// 기록 요청을 보냄
    public mutating func requested(id: String, company: String, submitted: CalendarDay, url: String) {
        entries.append(Entry(
            requestID: id, company: company, submitted: submitted.description, url: url,
            state: .requested, acknowledged: false
        ))
    }

    /// 12.0에 기록됨 → 검증 전. 요청 항목이 있으면 그것을 바꾸고, 없으면 넣는다 (같은 공고 · 같은 날은 한 번만)
    public mutating func recorded(id: String?, company: String, submitted: CalendarDay, url: String) {
        if let id, let index = entries.firstIndex(where: { $0.requestID == id }) {
            entries[index].state = .pending
            return
        }
        let day = submitted.description
        guard !entries.contains(where: {
            $0.submitted == day && $0.url == url && CompanyName.same($0.company, company)
        }) else { return }
        entries.append(Entry(
            requestID: id, company: company, submitted: day, url: url, state: .pending, acknowledged: false
        ))
    }

    /// 기록 실패를 사용자에게 바로 알렸다 → 목록에서 뺀다 (고쳐서 다시 기록하면 새 항목이 된다)
    public mutating func recordFailed(id: String) {
        entries.removeAll { $0.requestID == id && $0.state == .requested }
    }

    /// 앱 시작: 이전 실행에서 회신을 기다리던 기록을 12.0과 대조한다. 있으면 검증 전, 없으면 기록 실패
    public mutating func reconcile(isRecorded: (Entry) -> Bool) {
        for index in entries.indices where entries[index].state == .requested {
            entries[index].state = isRecorded(entries[index]) ? .pending : .recordFailed
        }
    }

    public func needsVerification(today: CalendarDay, now: Date = Date()) -> Bool {
        let waiting = pending
        guard !waiting.isEmpty else { return false }
        if let lastVerificationAt, now.timeIntervalSince(lastVerificationAt) < Self.verificationInterval {
            return false
        }
        if waiting.count >= Self.batchSize { return true }
        guard let last = entries.compactMap(\.day).max() else { return false }
        return last.days(until: today) >= Self.idleDays
    }

    public mutating func verificationRequested(at now: Date = Date()) {
        lastVerificationAt = now
    }

    /// 검증 결과를 반영한다. 결과에 없는 항목은 검증 전으로 남아 다음 검증에서 다시 묻는다.
    /// 결과에 공고 주소가 있으면 그 공고만 (같은 회사 · 같은 날 여러 공고를 구분한다)
    public mutating func apply(_ results: [VerificationResult]) {
        for result in results {
            let day = result.submitted.description
            let index = entries.firstIndex {
                $0.state == .pending && $0.submitted == day && CompanyName.same($0.company, result.company)
                    && (result.url == nil || $0.url == result.url)
            }
            if let index { entries[index].state = result.found ? .confirmed : .notFound }
        }
    }

    public mutating func acknowledgeAttention() {
        for index in entries.indices where entries[index].state == .notFound || entries[index].state == .recordFailed {
            entries[index].acknowledged = true
        }
    }
}

/// 검증 결과 한 줄: 그 회사 · 제출일(· 공고)의 지원 완료 메일이 있었는가
public struct VerificationResult: Equatable, Sendable {
    public let company: String
    public let submitted: CalendarDay
    public let url: String?
    public let found: Bool

    public init(company: String, submitted: CalendarDay, url: String? = nil, found: Bool) {
        self.company = company
        self.submitted = submitted
        self.url = url
        self.found = found
    }
}

extension CalendarDay {
    /// `self`부터 `other`까지 날 수 (그레고리력, 시간대 무관)
    public func days(until other: CalendarDay) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let from = calendar.date(from: DateComponents(year: year, month: month, day: day))
        let to = calendar.date(from: DateComponents(year: other.year, month: other.month, day: other.day))
        guard let from, let to else { return 0 }
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }
}
