import Testing
@testable import ChaeWooMiCore

private let day = CalendarDay(year: 2026, month: 10, day: 17)!

@Suite("외부 사이트: 입력한 회사명을 공고 글에서 찾아 법인 표기를 맞춘다")
struct CompanyNameFinderTests {
    @Test("법인 표기를 앞뒤 어느 쪽에 써도 찾는다", arguments: ["(주)가상전자 채용", "가상전자(주) 채용", "㈜ 가상전자 채용", "주식회사 가상전자 채용"])
    func finds(text: String) {
        #expect(CompanyNameFinder.legalNames(for: "가상전자", in: text).count == 1)
    }

    @Test("이름이 더 긴 다른 회사는 찾지 않는다")
    func longerNameIsOtherCompany() {
        #expect(CompanyNameFinder.legalNames(for: "가상전자", in: "(주)가상전자서비스, 신가상전자(주)").isEmpty)
    }

    @Test("공고에 없으면 비어 있고, 공백 차이는 하나로 친다")
    func missingAndSpacing() {
        #expect(CompanyNameFinder.legalNames(for: "가상전자", in: "가상전자 채용").isEmpty)
        #expect(CompanyNameFinder.legalNames(for: "가상전자", in: "(주)가상전자 (주) 가상전자").count == 1)
    }

    private func external(_ text: String) -> JobPage {
        JobPage(site: "careers.example.com", url: "https://careers.example.com/1", companies: [], postingText: text)
    }

    private func lookup(_ names: [String]) -> CompanyLookup {
        .resolve(candidates: names, status: .success([]), today: day)
    }

    @Test("외부 사이트에서 입력하면 공고의 표기로 일반 카드를 연다")
    func opensCompanyCard() {
        var model = CardModel()
        model.handle(.page(external("(주)가상전자 개발자 모집")), lookup: lookup)
        #expect(model.content == .manual(lookup: nil))
        model.handle(.nameEntered("가상전자"), lookup: lookup)
        guard case let .company(name, _) = model.content else {
            Issue.record("일반 카드가 아님")
            return
        }
        #expect(name == "(주)가상전자")
        #expect(model.page?.postingText == "(주)가상전자 개발자 모집")
    }

    @Test("공고에 표기가 여럿이면 고르게 하고, 없으면 입력한 이름을 쓴다")
    func manyOrNone() {
        var many = CardModel()
        many.handle(.page(external("(주)가상전자, 가상전자(유)")), lookup: lookup)
        many.handle(.nameEntered("가상전자"), lookup: lookup)
        #expect(many.content == .choosing(.init(extracted: ["가상전자"], existing: ["(주)가상전자", "가상전자(유)"])))

        var none = CardModel()
        none.handle(.page(external("개발자 모집")), lookup: lookup)
        none.handle(.nameEntered("가상전자"), lookup: lookup)
        guard case let .company(name, _) = none.content else {
            Issue.record("일반 카드가 아님")
            return
        }
        #expect(name == "가상전자")
    }

    @Test("지정 사이트 공고는 입력한 이름을 그대로 쓴다")
    func designatedSiteUntouched() {
        var model = CardModel()
        model.handle(.page(JobPage(site: "wanted", url: "u", companies: [], postingText: "(주)가상전자")), lookup: lookup)
        model.handle(.nameEntered("가상전자"), lookup: lookup)
        guard case let .company(name, _) = model.content else {
            Issue.record("일반 카드가 아님")
            return
        }
        #expect(name == "가상전자")
    }
}

@Suite("카드 첫 글자: 법인 표기를 건너뛴다 (스크린샷에서 \"(\"가 보임)")
struct CompanyInitialTests {
    @Test("법인 표기 · 기호를 건너뛰고 첫 글자를 보인다", arguments: [
        ("(주)가상테크", "가"), ("㈜ 가상테크", "가"), ("주식회사 가상테크", "가"), ("가상테크(주)", "가"),
        ("vcorp", "V"), ("[가상]테크", "가"), ("(주)", "?"), ("", "?")
    ])
    func initial(name: String, expected: String) {
        #expect(CompanyName(name).initial == expected)
    }
}
