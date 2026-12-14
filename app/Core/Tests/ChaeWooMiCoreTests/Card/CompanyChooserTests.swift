import Testing
@testable import ChaeWooMiCore

private let today = CalendarDay(year: 2026, month: 12, day: 13)!

private func record(_ company: String) -> ApplicationRecord {
    ApplicationRecord(
        company: company, role: "", lastSubmitted: CalendarDay(year: 2026, month: 9, day: 1)!,
        reapplyFrom: nil, status: "", note: ""
    )
}

/// 12.0에 비슷한 이름의 회사만 있다 ("가상전자서비스")
private let rows = [record("가상전자서비스(주)")]
private func lookup(_ names: [String]) -> CompanyLookup {
    .resolve(candidates: names, status: .success(rows), today: today)
}

private let posting = JobPage(site: "saramin", url: "https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=1", companies: ["가상전자(주)"])

@Suite("회사 선택 창: 고른 이름은 확정되고, 공고별로 기억한다 (실측: 선택이 안 눌리는 것처럼 반복)")
struct CompanyChooserTests {
    @Test("비슷한 회사만 있으면 선택 창이 뜬다 (공고의 회사명이 함께 있다)")
    func opensChooser() {
        var model = CardModel()
        model.handle(.page(posting), lookup: lookup)
        #expect(model.content == .choosing(.init(extracted: ["가상전자(주)"], existing: ["가상전자서비스(주)"])))
    }

    @Test("선택 창 맨 위 선택지: 공고의 회사명만, 12.0 후보와 같은 이름 · 빈 이름 · 중복은 뺀다 (리뷰봇 #74)")
    func extractedOptions() {
        let choice = CompanyMatcher.Choice(
            extracted: ["가상전자(주)", "(주)가상전자", "가상전자서비스", "(주)"],
            existing: ["가상전자서비스(주)"]
        )
        #expect(choice.extractedOptions == ["가상전자(주)"])
    }

    @Test("공고의 회사명을 고르면 선택 창이 다시 뜨지 않고 기록 없음 카드가 된다")
    func choosingExtractedIsFinal() {
        var model = CardModel()
        model.handle(.page(posting), lookup: lookup)
        model.handle(.chosen("가상전자(주)"), lookup: lookup)
        #expect(model.content == .company(name: "가상전자(주)", lookup: .clear(company: "가상전자(주)", info: nil)))
    }

    @Test("새 회사로 직접 입력한 이름도 확정된다, 12.0의 비슷한 회사를 고르면 그 기록으로 판정한다")
    func typedOrExisting() {
        var typed = CardModel()
        typed.handle(.page(posting), lookup: lookup)
        typed.handle(.chosen("가상전자"), lookup: lookup)
        guard case let .company(name, .clear) = typed.content else {
            Issue.record("확정되지 않음")
            return
        }
        #expect(name == "가상전자")

        var existing = CardModel()
        existing.handle(.page(posting), lookup: lookup)
        existing.handle(.chosen("가상전자서비스(주)"), lookup: lookup)
        guard case let .company(chosen, .caution) = existing.content else {
            Issue.record("기록으로 판정되지 않음")
            return
        }
        #expect(chosen == "가상전자서비스(주)")
    }

    @Test("12.0이 바뀌어 다시 조회해도 확정한 회사는 선택 창으로 돌아가지 않는다")
    func recheckKeepsConfirmed() {
        var model = CardModel()
        model.handle(.page(posting), lookup: lookup)
        model.handle(.chosen("가상전자(주)"), lookup: lookup)
        model.handle(.recheck, lookup: lookup)
        guard case .company = model.content else {
            Issue.record("선택 창으로 돌아감")
            return
        }
    }

    @Test("같은 공고를 다시 열면 고른 회사로 바로 카드, 다른 공고는 다시 묻는다")
    func rememberedPerPosting() {
        var model = CardModel()
        model.handle(.page(posting), lookup: lookup)
        model.handle(.chosen("가상전자(주)"), lookup: lookup)
        model.handle(.pageLeft, lookup: lookup)
        model.handle(.page(posting), lookup: lookup)
        guard case .company("가상전자(주)", _) = model.content else {
            Issue.record("기억하지 못함")
            return
        }
        #expect(model.confirmedCompany(forPosting: posting.url) == "가상전자(주)")
        let other = JobPage(site: "saramin", url: "https://www.saramin.co.kr/zf_user/jobs/view?rec_idx=2", companies: ["가상전자(주)"])
        model.handle(.page(other), lookup: lookup)
        guard case .choosing = model.content else {
            Issue.record("다른 공고인데 다시 묻지 않음")
            return
        }
    }

    @Test("지원 완료: 공고 번호로 확인됐고 그 공고에서 고른 회사가 있으면 확인 폼 없이 그 회사로 기록한다")
    func completionUsesConfirmed() {
        let complete = ApplyComplete(page: posting, verified: true)
        let ambiguous = lookup(posting.companies)
        #expect(complete.autoRecordCompany(lookup: ambiguous) == nil)
        #expect(complete.autoRecordCompany(lookup: ambiguous, confirmed: "가상전자(주)") == "가상전자(주)")
        let unverified = ApplyComplete(page: posting, verified: false)
        #expect(unverified.autoRecordCompany(lookup: ambiguous, confirmed: "가상전자(주)") == nil)
    }

    @Test("저장해 둔 공고별 회사로 시작하면 그 공고는 바로 그 회사 카드 (외부 사이트로 돌아옴 · 앱 재시작)")
    func restored() {
        var model = CardModel()
        model.restoreConfirmed([(posting.url, "가상전자(주)")])
        model.handle(.page(posting), lookup: lookup)
        guard case .company("가상전자(주)", _) = model.content else {
            Issue.record("저장한 회사를 쓰지 않음")
            return
        }
    }

    @Test("쓸 수 없는 이름은 기억하지 않고, 해시가 붙어 돌아와도 같은 공고로 본다, 500개를 넘으면 오래된 것부터 잊는다 (리뷰)")
    func rememberRules() {
        var model = CardModel()
        model.restoreConfirmed([("u#x", "(주)"), (posting.url, "가상전자(주)")])
        #expect(model.confirmedCompany(forPosting: "u") == nil)
        #expect(model.confirmedCompany(forPosting: posting.url + "#apply") == "가상전자(주)")
        model.restoreConfirmed((0..<CardModel.maxConfirmed).map { ("p\($0)", "가상\($0)") })
        #expect(model.confirmedList.count == CardModel.maxConfirmed)
        #expect(model.confirmedCompany(forPosting: posting.url) == nil)
    }

    @Test("12.0을 못 읽으면 고른 회사가 있어도 자동 기록하지 않는다 (리뷰)")
    func unavailableNeverAuto() {
        let complete = ApplyComplete(page: posting, verified: true)
        let failure = CompanyLookup.resolve(candidates: ["가상전자(주)"], status: .failure(.unreadable), today: today)
        #expect(complete.autoRecordCompany(lookup: failure, confirmed: "가상전자(주)") == nil)
    }

    @Test("확정 뒤 쓸 수 없는 이름을 입력하면 12.0이 바뀌어도 예전 확정 카드로 돌아가지 않는다 (리뷰)")
    func unusableEntryClearsConfirmed() {
        var model = CardModel()
        model.handle(.page(posting), lookup: lookup)
        model.handle(.chosen("가상전자(주)"), lookup: lookup)
        model.handle(.nameEntered("(주)"), lookup: lookup)
        model.handle(.recheck, lookup: lookup)
        guard case .manual = model.content else {
            Issue.record("예전 확정 카드로 돌아감")
            return
        }
    }
}
