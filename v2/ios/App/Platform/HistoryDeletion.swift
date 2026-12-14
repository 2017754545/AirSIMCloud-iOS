import Foundation

struct HistoryCallReference: Encodable, Sendable {
    let gatewayId, callId: String
    let generation: Int
    let actualLineId: String
    init(_ call: CallDTO) { gatewayId=call.gatewayId; callId=call.callId; generation=call.generation; actualLineId=call.actualLineId }
}
struct HistoryMessageReference: Encodable, Sendable {
    let gatewayId, deliveryId, actualLineId: String
    init(_ message: SMSDTO) { gatewayId=message.gatewayId; deliveryId=message.deliveryId; actualLineId=message.actualLineId }
}
struct HistoryDeleteRequest: Encodable, Sendable {
    var calls: [HistoryCallReference] = []
    var messages: [HistoryMessageReference] = []
    var threads: [HistoryMessageReference] = []
}
private struct HistoryDeleteResponse: Decodable, Sendable { let deleted: Bool }

extension CloudStore {
    @discardableResult
    func deleteHistory(calls selectedCalls: [CallDTO] = [], messages selectedMessages: [SMSDTO] = [], threads selectedThreads: [SMSDTO] = []) async -> Bool {
        guard !deletingHistory, let auth=credentials else { return false }
        let count=selectedCalls.count+selectedMessages.count+selectedThreads.count
        guard (1...200).contains(count) else { errorMessage="请每次选择 1 至 200 条记录"; return false }
        guard selectedCalls.allSatisfy({ $0.state=="ended" }) else { errorMessage="请先结束通话，再删除通话记录"; return false }
        // Capture the visible snapshot; arrivals during the request are not part of this deletion.
        let threadIDs=Set(selectedThreads.map(\.threadId))
        let removedMessages=Set(selectedMessages.map(\.id)).union(messages.filter { threadIDs.contains($0.threadId) }.map(\.id))
        let removedCalls=Set(selectedCalls.map(\.id))
        let anchors=selectedThreads.map { selected in
            messages.filter { $0.threadId==selected.threadId }.max {
                ($0.receivedAt ?? $0.occurredAt)<($1.receivedAt ?? $1.occurredAt)
            } ?? selected
        }
        deletingHistory=true; historyRevision += 1
        defer { if credentials?.identity==auth.identity { deletingHistory=false } }
        do {
            if !previewMode {
                let result=try await api.post(HistoryDeleteResponse.self,path:"history/delete",body:HistoryDeleteRequest(
                    calls:selectedCalls.map(HistoryCallReference.init),messages:selectedMessages.map(HistoryMessageReference.init),threads:anchors.map(HistoryMessageReference.init)),auth:auth)
                guard result.deleted else { throw CloudError.invalidResponse }
            }
            guard credentials?.identity==auth.identity else { return false }
            historyRevision += 1
            calls.removeAll { removedCalls.contains($0.id) }
            messages.removeAll { removedMessages.contains($0.id) }
            if let openedCall,removedCalls.contains(openedCall.id) { self.openedCall=nil }
            if let openedMessage,removedMessages.contains(openedMessage.id) { self.openedMessage=nil }
            return true
        } catch {
            if credentials?.identity==auth.identity { errorMessage=error.userFacingDescription }
            return false
        }
    }
}
