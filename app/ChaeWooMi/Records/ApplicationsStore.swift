import ChaeWooMiCore
import Foundation
import Observation

/// 기록한 지원의 검증 대기 목록 (앱 전용 파일, 볼트 아님)과 일괄 검증.
/// 검증은 검증 전 30건 이상 · 마지막 지원일에서 3일 이상 지났을 때 JOB-ANALYSIS에 한 번에 묻는다 (사용자 결정 2026-11-30).
/// 판단은 Core `ApplicationLedger`가 하고, 여기서는 파일 읽기 · 쓰기와 요청 전송만 한다.
@MainActor
@Observable
final class ApplicationsStore {
    private(set) var ledger = ApplicationLedger()

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let sessions: SessionHub
    @ObservationIgnored private let fileURL: URL
    /// 회신을 기다리는 검증 요청과 보낸 때 (오래 회신이 없으면 다시 보낸다)
    @ObservationIgnored private var verifying: (id: String, sentAt: Date)?
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// 한 번에 묻는 최대 건수 (요청 글이 지나치게 길어지지 않게)
    static let maxItemsPerRequest = 50
    static let replyTimeout: TimeInterval = 6 * 60 * 60
    static let idPrefix = "ver-"

    init(settings: AppSettings, sessions: SessionHub, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.settings = settings
        self.sessions = sessions
        fileURL = home.appendingPathComponent("Library/Application Support/ChaeWooMi/applications.json")
    }

    /// 앱 시작: 파일을 읽고, 이전 실행에서 회신을 기다리던 기록을 12.0과 대조하고,
    /// 조건이 맞으면 검증하고, 한 시간마다 조건을 다시 본다
    func start(records: [ApplicationRecord]) {
        load()
        ledger.reconcile { entry in
            entry.day.map { RecordTracker.isRecorded(company: entry.company, submitted: $0, in: records) } ?? false
        }
        save()
        checkVerification()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60 * 60))
                self?.checkVerification()
            }
        }
    }

    /// 기록 요청을 보냄 (앱을 다시 켜도 잃지 않게 바로 저장)
    func requested(id: String, company: String, submitted: CalendarDay, url: String) {
        ledger.requested(id: id, company: company, submitted: submitted, url: url)
        save()
    }

    /// 12.0에 기록됨 → 검증 전으로
    func recorded(id: String, company: String, submitted: CalendarDay, url: String) {
        ledger.recorded(id: id, company: company, submitted: submitted, url: url)
        save()
        checkVerification()
    }

    /// 기록 실패를 카드로 알림 → 목록에서 뺀다
    func recordFailed(id: String) {
        ledger.recordFailed(id: id)
        save()
    }

    /// 지원 검증 회신. 늦게 온 이전 요청의 회신도 받는다 (같은 항목만 바꾸므로 안전하다)
    func received(_ reply: SessionReply) {
        guard reply.id.hasPrefix(Self.idPrefix) else { return }
        if reply.id == verifying?.id { verifying = nil }
        // 실패하면 그대로 두고 다음 조건 확인 때 다시 묻는다
        guard reply.outcome == .completed else { return }
        ledger.apply(reply.verifications)
        save()
    }

    /// 재시작 모달의 확인 버튼
    func acknowledgeAttention() {
        ledger.acknowledgeAttention()
        save()
    }

    private func checkVerification() {
        if let verifying, Date().timeIntervalSince(verifying.sentAt) < Self.replyTimeout { return }
        guard ledger.needsVerification(today: .today()) else { return }
        let items = ledger.pending.prefix(Self.maxItemsPerRequest).compactMap { entry in
            entry.day.map { VerifyItem(company: entry.company, submitted: $0, url: entry.url) }
        }
        guard !items.isEmpty else { return }
        let id = Self.idPrefix + UUID().uuidString.prefix(8).lowercased()
        verifying = (id, Date())
        ledger.verificationRequested()
        save()
        let roster = settings.sessionRoster
        Task {
            // 세션이 꺼져 있으면 다음 확인 때 다시 묻는다
            if await sessions.send(.verify(items: Array(items)), id: id, roster: roster) != nil, verifying?.id == id {
                verifying = nil
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(ApplicationLedger.self, from: data) else { return }
        ledger = saved
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(ledger) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
