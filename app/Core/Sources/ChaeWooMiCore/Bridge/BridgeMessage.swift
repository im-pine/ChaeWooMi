import Foundation

/// 확장 → 앱 메시지. 예시는 저장소 루트 `protocol/examples/` (TS 테스트와 공용).
public enum ExtensionToApp: Equatable, Sendable {
    case hello(extensionVersion: String)
    /// 지정 사이트 공고 (회사명 후보는 구조화 데이터 → 메타 → DOM 순, 비면 추출 실패)
    case jobPage(JobPage)
    /// 공고가 아닌 페이지 · 다른 탭으로 옮김 → 이전 회사 결과를 지운다 (WEB-015)
    case pageLeft
    /// 지원 버튼이 카드 자리를 가리는가 (APP-015)
    case applyButton(covering: Bool)
    /// 지원 완료 화면 감지 (HIS-017)
    case applyComplete(ApplyComplete)
    /// 다시 읽기 요청을 받았지만 지금 탭이 지정 사이트 공고가 아님 → 새로고침을 건너뛰고 직접 입력으로
    case notPosting
}

public struct JobPage: Codable, Equatable, Sendable {
    public let site: String
    public let url: String
    public let companies: [String]
    public let title: String?
    /// 없으면 공고 원문을 찾지 못함 (WEB-011)
    public let postingText: String?

    public init(site: String, url: String, companies: [String], title: String? = nil, postingText: String? = nil) {
        self.site = site
        self.url = url
        self.companies = companies
        self.title = title
        self.postingText = postingText
    }

    /// 외부 사이트(동기화로 읽음)인가. 사이트 값이 설정 id가 아니라 호스트 이름이다
    public var isExternal: Bool { site.contains(".") }
}

/// 지원 완료 화면 감지. 공고 정보(원문 없음)와, 완료 화면이 그 공고의 것임을 확인했는지.
public struct ApplyComplete: Equatable, Sendable {
    public let page: JobPage
    /// 완료 화면 주소의 공고 번호가 이 공고와 같음. 예전 확장이 보내 값이 없으면 false
    public let verified: Bool

    public init(page: JobPage, verified: Bool) {
        self.page = page
        self.verified = verified
    }

    /// 사람 확인 없이 기록해도 되는 회사. 완료 화면이 그 공고의 것이고 회사가 확정됐을 때만.
    /// `confirmed`: 이 공고에서 사용자가 고르거나 입력한 회사 (비슷한 회사가 있어 선택 창을 거친 경우)
    public func autoRecordCompany(lookup: CompanyLookup, confirmed: String? = nil) -> String? {
        guard verified else { return nil }
        switch lookup {
        // 12.0을 읽은 상태에서만 고른 회사를 쓴다 (못 읽으면 재지원 판정 없이 기록하지 않는다)
        case .caution, .clear, .needsChoice:
            if let confirmed { return confirmed }
        case .needsName, .unavailable:
            return nil
        }
        switch lookup {
        case let .caution(company, _), let .clear(company, _): return company
        default: return nil
        }
    }
}

extension ApplyComplete: Codable {
    private enum CodingKeys: String, CodingKey {
        case verified
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        page = try JobPage(from: decoder)
        verified = try container.decodeIfPresent(Bool.self, forKey: .verified) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        try page.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(verified, forKey: .verified)
    }
}

/// 앱 → 확장 메시지
public enum AppToExtension: Equatable, Sendable {
    case ack(appVersion: String)
    /// 지원 사이트 설정 (앱 소유 파일). 확장은 이 설정으로 공고 페이지를 알아본다
    case siteConfig(SiteConfig)
    /// 지금 보고 있는 탭을 다시 읽어 달라 (카드의 "지원 이력 확인" 버튼). `reload`면 그 탭을 새로고침한다 (지정 사이트만)
    case rescan(reload: Bool)
}

extension ExtensionToApp: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, extensionVersion, covering
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "hello":
            self = .hello(extensionVersion: try container.decode(String.self, forKey: .extensionVersion))
        case "jobPage":
            self = .jobPage(try JobPage(from: decoder))
        case "pageLeft":
            self = .pageLeft
        case "applyButton":
            self = .applyButton(covering: try container.decode(Bool.self, forKey: .covering))
        case "applyComplete":
            self = .applyComplete(try ApplyComplete(from: decoder))
        case "notPosting":
            self = .notPosting
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "모르는 type: \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .hello(version):
            try container.encode("hello", forKey: .type)
            try container.encode(version, forKey: .extensionVersion)
        case let .jobPage(page):
            try container.encode("jobPage", forKey: .type)
            try page.encode(to: encoder)
        case .pageLeft:
            try container.encode("pageLeft", forKey: .type)
        case let .applyButton(covering):
            try container.encode("applyButton", forKey: .type)
            try container.encode(covering, forKey: .covering)
        case let .applyComplete(complete):
            try container.encode("applyComplete", forKey: .type)
            try complete.encode(to: encoder)
        case .notPosting:
            try container.encode("notPosting", forKey: .type)
        }
    }
}

extension AppToExtension: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, appVersion, config, reload
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "ack":
            self = .ack(appVersion: try container.decode(String.self, forKey: .appVersion))
        case "siteConfig":
            self = .siteConfig(try container.decode(SiteConfig.self, forKey: .config))
        case "rescan":
            self = .rescan(reload: try container.decodeIfPresent(Bool.self, forKey: .reload) ?? false)
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "모르는 type: \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .ack(version):
            try container.encode("ack", forKey: .type)
            try container.encode(version, forKey: .appVersion)
        case let .siteConfig(config):
            try container.encode("siteConfig", forKey: .type)
            try container.encode(config, forKey: .config)
        case let .rescan(reload):
            try container.encode("rescan", forKey: .type)
            if reload { try container.encode(true, forKey: .reload) }
        }
    }
}
