import Foundation
import Testing
@testable import ChaeWooMiCore

private func day(_ text: String) -> CalendarDay { CalendarDay(leadingIn: text)! }

private func ledger(_ count: Int, on submitted: String) -> ApplicationLedger {
    var ledger = ApplicationLedger()
    for index in 0..<count {
        ledger.recorded(id: nil, company: "가상회사\(index)", submitted: day(submitted), url: "u")
    }
    return ledger
}

@Suite("지원 검증 대기 목록 (사용자 결정 2026-11-30: 지원 여부는 바로, 검증은 일괄)")
struct ApplicationLedgerTests {
    @Test("검증 전이 30건 이상이면 검증한다, 29건이면 (3일이 안 지났으면) 하지 않는다")
    func batchSize() {
        #expect(!ledger(29, on: "2026-11-30").needsVerification(today: day("2026-11-30")))
        #expect(ledger(30, on: "2026-11-30").needsVerification(today: day("2026-11-30")))
    }

    @Test("마지막 지원일에서 3일 이상 지나면 1건이어도 검증한다")
    func idleDays() {
        let one = ledger(1, on: "2026-11-27")
        #expect(!one.needsVerification(today: day("2026-11-29")))
        #expect(one.needsVerification(today: day("2026-11-30")))
        #expect(!ApplicationLedger().needsVerification(today: day("2026-12-31")))
    }

    @Test("마지막 지원일은 가장 최근 지원 기준이다 (검증이 끝난 지원 포함)")
    func lastApplicationCountsAll() {
        var ledger = ledger(1, on: "2026-11-20")
        ledger.recorded(id: nil, company: "가상최근", submitted: day("2026-11-29"), url: "u")
        ledger.apply([VerificationResult(company: "가상최근", submitted: day("2026-11-29"), found: true)])
        #expect(!ledger.needsVerification(today: day("2026-11-30")))
    }

    @Test("검증 결과: 확인은 확인됨, 메일 없음은 재시작 알림 대상, 결과 없는 항목은 검증 전으로 남는다")
    func applyResults() {
        var ledger = ApplicationLedger()
        ledger.recorded(id: nil, company: "(주)가상전자", submitted: day("2026-11-30"), url: "u")
        ledger.recorded(id: nil, company: "가상물산", submitted: day("2026-11-30"), url: "u")
        ledger.recorded(id: nil, company: "가상건설", submitted: day("2026-11-30"), url: "u")
        ledger.apply([
            VerificationResult(company: "가상전자 주식회사", submitted: day("2026-11-30"), found: true),
            VerificationResult(company: "가상물산", submitted: day("2026-11-30"), found: false)
        ])
        #expect(ledger.entries.map(\.state) == [.confirmed, .notFound, .pending])
        #expect(ledger.needsAttention.map(\.company) == ["가상물산"])
        ledger.acknowledgeAttention()
        #expect(ledger.needsAttention.isEmpty)
    }

    @Test("같은 회사 · 같은 날은 한 번만 넣고, 파일로 저장했다가 그대로 읽는다")
    func dedupeAndCodable() throws {
        var ledger = ledger(1, on: "2026-11-30")
        ledger.recorded(id: nil, company: "가상회사0", submitted: day("2026-11-30"), url: "u")
        #expect(ledger.entries.count == 1)
        let data = try JSONEncoder().encode(ledger)
        #expect(try JSONDecoder().decode(ApplicationLedger.self, from: data) == ledger)
    }

    @Test("기록 요청 → 12.0 반영 → 검증 전, 앱을 다시 켜면 12.0에 없는 요청은 기록 실패로 알린다 (리뷰)")
    func requestedLifecycle() {
        var ledger = ApplicationLedger()
        ledger.requested(id: "r-1", company: "가상전자", submitted: day("2026-11-30"), url: "u1")
        ledger.requested(id: "r-2", company: "가상물산", submitted: day("2026-11-30"), url: "u2")
        ledger.requested(id: "r-3", company: "가상건설", submitted: day("2026-11-30"), url: "u3")
        ledger.recorded(id: "r-1", company: "가상전자", submitted: day("2026-11-30"), url: "u1")
        ledger.recordFailed(id: "r-3")
        ledger.reconcile { _ in false }
        #expect(ledger.entries.map(\.state) == [.pending, .recordFailed])
        #expect(ledger.needsAttention.map(\.company) == ["가상물산"])
    }

    @Test("같은 회사 · 같은 날 두 공고는 따로 두고, 결과의 공고 주소로 구분한다 (리뷰)")
    func sameCompanySameDay() {
        var ledger = ApplicationLedger()
        ledger.recorded(id: nil, company: "가상전자", submitted: day("2026-11-30"), url: "u1")
        ledger.recorded(id: nil, company: "가상전자", submitted: day("2026-11-30"), url: "u2")
        ledger.apply([
            VerificationResult(company: "가상전자", submitted: day("2026-11-30"), url: "u2", found: true),
            VerificationResult(company: "가상전자", submitted: day("2026-11-30"), url: "u1", found: false)
        ])
        #expect(ledger.entries.map(\.state) == [.notFound, .confirmed])
    }

    @Test("검증을 요청하면 하루 동안은 다시 묻지 않는다 (결과를 빠뜨린 항목으로 매시간 반복하지 않게, 리뷰)")
    func verificationInterval() {
        var ledger = ledger(30, on: "2026-11-30")
        let now = Date(timeIntervalSince1970: 1_000_000)
        ledger.verificationRequested(at: now)
        #expect(!ledger.needsVerification(today: day("2026-11-30"), now: now.addingTimeInterval(23 * 3600)))
        #expect(ledger.needsVerification(today: day("2026-11-30"), now: now.addingTimeInterval(24 * 3600)))
    }

    @Test("날 수 계산은 달 · 해를 넘겨도 맞다")
    func days() {
        #expect(day("2026-11-28").days(until: day("2026-12-01")) == 3)
        #expect(day("2026-12-31").days(until: day("2027-01-01")) == 1)
    }
}

@Suite("지원 검증 요청 · 회신")
struct VerifyRequestTests {
    @Test("한 요청에 항목마다 회사 · 제출일 · 공고 주소를 적고, 12.0은 고치지 않게 한다")
    func requestText() {
        let request = SessionRequest.verify(items: [
            VerifyItem(company: "가상전자(주)", submitted: day("2026-11-30"), url: "https://a/1"),
            VerifyItem(company: "가상물산", submitted: day("2026-11-29"), url: "https://b/2")
        ])
        let text = request.text(id: "v1")
        #expect(request.role == .jobAnalysis)
        #expect(request.company == nil)
        #expect(text.hasPrefix("[채우미 요청] 지원 검증 id=v1\n건수: 2\n"))
        #expect(text.contains("- 가상전자(주) | 2026-11-30 | https://a/1\n- 가상물산 | 2026-11-29 | https://b/2"))
        #expect(text.contains("12.0은 고치지 않는다"))
        #expect(text.contains("메일 없음: <회사> | <YYYY-MM-DD> | <공고 주소>"))
    }

    @Test("지원 기록 요청은 메일을 기다리지 않고 12.0만 바로 갱신하게 한다")
    func fastRecordText() {
        let text = SessionRequest.record(
            company: "가상전자", role: "개발", platform: "사람인", submitted: day("2026-11-30"), url: "u"
        ).text(id: "r")
        #expect(text.contains("12.0 지원 현황만 바로 갱신하고 바로 회신한다. 지원 완료 메일을 기다리거나 확인하지 않는다"))
    }

    @Test("회신의 확인 · 메일 없음 줄을 읽고, 모양이 틀린 줄은 버린다")
    func parsesResults() throws {
        let reply = try #require(SessionReply.parse("""
        [채우미 회신] id=v1 결과=완료
        확인: 가상전자(주) | 2026-11-30 | https://a/1
        메일 없음: 가상물산 | 2026-11-29
        확인: 날짜없음
        메일 없음:  | 2026-11-29
        """))
        #expect(reply.verifications == [
            VerificationResult(company: "가상전자(주)", submitted: day("2026-11-30"), url: "https://a/1", found: true),
            VerificationResult(company: "가상물산", submitted: day("2026-11-29"), found: false)
        ])
    }
}
