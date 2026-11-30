import AppKit
import ChaeWooMiCore
import SwiftUI

/// 앱 재시작 때: 검증에서 지원 완료 메일을 찾지 못했거나 12.0에 기록되지 않은 지원 목록. 없으면 띄우지 않는다 (사용자 결정 2026-11-30)
@MainActor
final class NotFoundWindowController {
    private var window: NSWindow?
    private let store: ApplicationsStore

    init(store: ApplicationsStore) {
        self.store = store
    }

    func showIfNeeded() {
        guard !store.ledger.needsAttention.isEmpty else { return }
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let view = NotFoundView(store: store) { [weak self] in
            self?.store.acknowledgeAttention()
            self?.window?.close()
        }
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = NSHostingController(rootView: view)
        window.title = "지원 확인 필요"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.center()
        return window
    }
}

private struct NotFoundView: View {
    let store: ApplicationsStore
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("확인이 필요한 지원").font(.system(size: 14, weight: .semibold))
            Text("메일 없음: 지원하지 않았는데 지원으로 기록됐을 수 있습니다. 기록 안 됨: 12.0에 없으니 상세에서 다시 기록하세요.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            List(store.ledger.needsAttention, id: \.self) { entry in
                HStack {
                    Text(entry.company).font(.system(size: 12))
                    Spacer()
                    Text(entry.state == .notFound ? "메일 없음" : "기록 안 됨")
                        .font(.system(size: 11)).foregroundStyle(.red)
                    Text(entry.submitted).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("확인", action: confirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 420, height: 360)
    }
}
