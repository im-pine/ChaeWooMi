/// 플로팅 카드에 무엇을 보일지 (기능명세 상태 규칙: 페이지 · 기업 · 재지원).
/// 공고 이동마다 이전 회사 결과를 지우고 새로 조회한다 (WEB-015).
public struct CardModel: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// 지정 외 사이트 · 공고 아닌 페이지 → 표시 없음 (런처만)
        case hidden
        /// 회사 확정 후 결과 (재지원 주의 / 라벨 없음 / 조회 불가)
        case company(name: String, lookup: CompanyLookup)
        /// 회사 선택 모달 (MAT-005)
        case choosing(CompanyMatcher.Choice)
        /// 수동 카드: 회사명 직접 입력 (WEB-007 · APP-018). 마지막 조회 결과가 있으면 함께
        case manual(lookup: CompanyLookup?)
    }

    public enum Event: Equatable, Sendable {
        case page(JobPage)
        case pageLeft
        /// Dock 우클릭 `플로팅 활성화` (APP-018)
        case manualActivated
        /// 수동 카드 · 회사명 수정에서 입력 (WEB-008)
        case nameEntered(String)
        /// 회사 선택 모달에서 기존 회사 또는 `새 회사로 추가`
        case chosen(String)
        /// 카드 닫기
        case dismissed
        /// 12.0이 바뀜 → 마지막 조회를 다시 한다 (볼트 파일 감시)
        case recheck
    }

    public private(set) var content: Content = .hidden
    /// 지금 공고 (지정 사이트). 수동 활성화면 nil
    public private(set) var page: JobPage?
    /// 수동 카드를 사용자가 직접 띄웠는가 (공고 이동으로 사라지지 않음)
    public private(set) var manualPinned = false
    /// 마지막으로 조회한 회사명 (다시 조회용)
    public private(set) var lastQuery: [String]?
    /// 마지막 조회가 사용자가 고르거나 입력해 확정한 이름인가 (다시 조회해도 선택 창을 띄우지 않는다)
    private var lastQueryConfirmed = false
    /// 공고 주소(해시 뺀)별로 사용자가 확정한 회사. 같은 공고를 다시 보거나 지원 완료를 기록할 때 다시 묻지 않는다
    public private(set) var confirmedByPosting: [String: String] = [:]
    /// 기억한 순서 (오래된 것부터 잊는다)
    private var confirmedOrder: [String] = []
    public static let maxConfirmed = 500

    /// 이 공고에서 사용자가 확정한 회사
    public func confirmedCompany(forPosting url: String) -> String? {
        confirmedByPosting[Self.postingKey(url)]
    }

    /// 저장해 둔 공고별 확정 회사로 시작한다 (앱을 다시 켜도 같은 공고는 다시 묻지 않는다). 쓸 수 없는 이름은 버린다
    public mutating func restoreConfirmed(_ saved: [(posting: String, company: String)]) {
        for (posting, company) in saved { setConfirmed(company, forPosting: posting) }
    }

    /// 저장할 순서 그대로의 목록
    public var confirmedList: [(posting: String, company: String)] {
        confirmedOrder.compactMap { key in confirmedByPosting[key].map { (key, $0) } }
    }

    /// 같은 공고인지는 해시를 뺀 주소로 본다 (외부 사이트는 `#apply` 등이 붙어 돌아온다)
    static func postingKey(_ url: String) -> String {
        String(url.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? Substring(url))
    }

    private mutating func setConfirmed(_ company: String, forPosting url: String) {
        guard CompanyName(company).isUsable else { return }
        let key = Self.postingKey(url)
        confirmedOrder.removeAll { $0 == key }
        confirmedOrder.append(key)
        confirmedByPosting[key] = company
        while confirmedOrder.count > Self.maxConfirmed {
            confirmedByPosting[confirmedOrder.removeFirst()] = nil
        }
    }

    public init() {}

    /// 이벤트를 반영한다. `lookup`은 회사명 후보로 12.0을 조회하는 함수
    public mutating func handle(_ event: Event, lookup: ([String]) -> CompanyLookup) {
        switch event {
        case let .page(page):
            self.page = page
            manualPinned = false
            // 이 공고에서 이미 회사를 골랐으면 다시 묻지 않는다
            if let confirmed = confirmedCompany(forPosting: page.url), CompanyName(confirmed).isUsable {
                confirm(confirmed, lookup: lookup)
                return
            }
            lastQuery = page.companies
            lastQueryConfirmed = false
            content = Self.content(for: lookup(page.companies))
        case .pageLeft:
            page = nil
            if !manualPinned {
                content = .hidden
                lastQuery = nil
            }
        case .manualActivated:
            manualPinned = true
            lastQuery = nil
            content = .manual(lookup: nil)
        case let .nameEntered(typed):
            let forms = Self.legalNames(for: typed, on: page)
            // 공고에 표기가 여럿이면 고르게 한다. 임의로 확정하지 않는다 (MAT-005)
            if forms.count > 1 {
                content = .choosing(CompanyMatcher.Choice(extracted: [typed], existing: forms))
                return
            }
            let name = forms.first ?? typed
            lastQueryConfirmed = false
            lastQuery = CompanyName(name).isUsable ? [name] : nil
            content = Self.enteredContent(name, lookup: lookup, manual: manualPinned || page == nil)
            remember(content)
        case let .chosen(name):
            confirm(name, lookup: lookup)
        case .recheck:
            recheck(lookup: lookup)
        case .dismissed:
            // 사용자가 입력하지 않은 이전 후보로 다시 조회하지 않도록 비운다
            manualPinned = false
            lastQuery = nil
            content = page == nil ? .hidden : .manual(lookup: nil)
        }
    }

    /// 외부 사이트 공고의 제목 · 원문에서 찾은 법인 표기
    private static func legalNames(for name: String, on page: JobPage?) -> [String] {
        guard let page, page.isExternal else { return [] }
        return CompanyNameFinder.legalNames(for: name, in: "\(page.title ?? "")\n\(page.postingText ?? "")")
    }

    private mutating func recheck(lookup: ([String]) -> CompanyLookup) {
        guard let lastQuery, content != .hidden else { return }
        if lastQueryConfirmed, let name = lastQuery.first {
            content = Self.content(for: Self.confirmedLookup(name, lookup: lookup))
        } else if case .manual = content {
            content = .manual(lookup: lookup(lastQuery))
        } else {
            content = Self.content(for: lookup(lastQuery))
        }
    }

    /// 사용자가 고르거나 입력한 이름으로 확정한다. 비슷한 회사가 있어도 선택 창을 다시 띄우지 않는다
    /// (실측: 고른 이름을 다시 조회하면 또 선택 창이 떠서 확인이 안 눌리는 것처럼 보였다)
    private mutating func confirm(_ name: String, lookup: ([String]) -> CompanyLookup) {
        guard CompanyName(name).isUsable else { return }
        lastQuery = [name]
        lastQueryConfirmed = true
        content = Self.content(for: Self.confirmedLookup(name, lookup: lookup))
        if let page { setConfirmed(name, forPosting: page.url) }
    }

    /// 확정한 이름의 조회: 12.0에 정확히 같은 회사가 있으면 그 판정, 비슷한 회사만 있으면 기록 없음
    static func confirmedLookup(_ name: String, lookup: ([String]) -> CompanyLookup) -> CompanyLookup {
        let result = lookup([name])
        if case .needsChoice = result { return .clear(company: CompanyName(name).original, info: nil) }
        return result
    }

    /// 공고 카드에서 이름을 입력해 회사가 정해지면 그 공고의 회사로 기억한다
    private mutating func remember(_ content: Content) {
        guard let page, case let .company(name, _) = content else { return }
        setConfirmed(name, forPosting: page.url)
    }

    /// 조회 결과 → 보일 내용. 회사명이 없으면 수동 카드
    static func content(for result: CompanyLookup) -> Content {
        switch result {
        case .needsName: .manual(lookup: nil)
        case let .needsChoice(choice): .choosing(choice)
        case let .caution(company, _), let .clear(company, _): .company(name: company, lookup: result)
        case .unavailable: .company(name: "", lookup: result)
        }
    }

    /// 빈 이름은 조회하지 않는다 (WEB-008). 수동 카드에서는 결과를 수동 카드 안에 보인다
    private static func enteredContent(_ name: String, lookup: ([String]) -> CompanyLookup, manual: Bool) -> Content {
        guard CompanyName(name).isUsable else { return .manual(lookup: nil) }
        let result = lookup([name])
        if manual, case .needsChoice = result { return content(for: result) }
        return manual ? .manual(lookup: result) : content(for: result)
    }
}
