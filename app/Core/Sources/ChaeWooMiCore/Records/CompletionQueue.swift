/// 차례를 기다리는 지원 완료 감지. 두 곳에 잇달아 지원하면 앞 기록이 끝나기 전에 다음 감지가 온다.
/// 앞 지원의 기록 요청을 보냈거나 사용자가 카드를 닫으면 다음을 시작한다 (기록 결과는 기다리지 않는다).
public struct CompletionQueue: Equatable, Sendable {
    private var waiting: [ApplyComplete] = []

    public init() {}

    public mutating func push(_ complete: ApplyComplete) {
        waiting.append(complete)
    }

    /// 지금 시작할 지원 완료. 먼저 온 순서대로 준다. 앞 지원을 처리 중이면 nil
    public mutating func next(presenting: Bool, phase: RecordWorkflow.Phase) -> ApplyComplete? {
        guard !waiting.isEmpty, Self.isReady(presenting: presenting, phase: phase) else { return nil }
        return waiting.removeFirst()
    }

    /// 실패 카드 · 교정 폼은 사용자가 닫을 때까지 지켜 준다 (덮으면 그 지원을 잃는다)
    private static func isReady(presenting: Bool, phase: RecordWorkflow.Phase) -> Bool {
        if !presenting { return true }
        if case .requested = phase { return true }
        return false
    }
}
