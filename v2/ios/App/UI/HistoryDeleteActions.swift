import SwiftUI

struct CallHistoryDeleteActions: ViewModifier {
    let store: CloudStore
    let call: CallDTO
    func body(content: Content) -> some View {
        content.contextMenu {
            Button("删除通话记录", systemImage:"trash", role:.destructive) { Task { await store.deleteHistory(calls:[call]) } }
                .disabled(call.state != "ended" || store.deletingHistory)
        }
    }
}
