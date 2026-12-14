import Foundation

struct NotificationTarget: Sendable, Equatable {
    let eventId, event, gatewayId: String
    let accountId, deviceId: String?
    let sequence: Int?
    init?(userInfo: [AnyHashable: Any]) {
        func identifier(_ key: String) -> String? {
            guard let value = userInfo[key] as? String, !value.isEmpty, value.utf8.count <= 128,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            return value
        }
        guard let eventId = identifier("event_id"), let gatewayId = identifier("gateway_id"),
              let event = identifier("event"), ["sms.received", "sms.sent", "call.incoming", "call.ended", "call.missed", "voicemail.received"].contains(event),
              userInfo["account_id"] == nil || identifier("account_id") != nil,
              userInfo["device_id"] == nil || identifier("device_id") != nil,
              userInfo["sequence"] == nil || (userInfo["sequence"] as? Int).map({ $0 > 0 }) == true else { return nil }
        self.eventId = eventId; self.event = event; self.gatewayId = gatewayId
        accountId = identifier("account_id"); deviceId = identifier("device_id"); sequence = userInfo["sequence"] as? Int
    }
    func permits(_ auth: SessionCredentials) -> Bool {
        permits(auth.owner)
    }
    func permits(_ owner: SessionOwner) -> Bool {
        (accountId.map { $0.utf8.elementsEqual(owner.accountId.utf8) } ?? true)
            && (deviceId.map { $0.utf8.elementsEqual(owner.deviceId.utf8) } ?? true)
    }
    func matches(_ value: CloudEventDTO) -> Bool {
        value.eventId == eventId && value.event == event && value.gatewayId == gatewayId && (sequence == nil || sequence == value.sequence)
    }
}

extension CloudStore {
    func queueNotification(_ target: NotificationTarget) {
        notificationTask?.cancel(); notificationTask = nil
        notificationRevision = UUID(); pendingNotification = target; notificationOwner = credentials?.owner
        processPendingNotification()
    }
    func processPendingNotification() {
        guard notificationTask == nil, !busy, let target = pendingNotification, let auth = credentials else { return }
        guard target.permits(auth), notificationOwner == nil || notificationOwner == auth.owner else {
            pendingNotification = nil; notificationOwner = nil
            errorMessage = "这条通知属于其他账号或设备，请切换到对应账号后查看"
            return
        }
        let revision = notificationRevision
        notificationOwner = auth.owner
        notificationOpening = true
        notificationTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveNotification(target, auth: auth, revision: revision)
            if self.notificationRevision == revision {
                self.notificationTask = nil; self.pendingNotification = nil; self.notificationOwner = nil; self.notificationOpening = false
            }
        }
    }
    func waitForNotificationRouting() async { await notificationTask?.value }
    private func resolveNotification(_ target: NotificationTarget, auth: SessionCredentials, revision: UUID) async {
        guard let segment = target.eventId.addingPercentEncoding(withAllowedCharacters:
            .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))) else { return }
        do {
            let result = try await api.get(CloudEventResponse.self, path: "events/\(segment)", auth: auth)
            guard !Task.isCancelled, notificationRevision == revision, credentials?.identity == auth.identity else { return }
            guard target.matches(result.event) else { throw CloudError.invalidResponse }
            guard await refresh(), credentials?.identity == auth.identity,
                  !Task.isCancelled, notificationRevision == revision else { return }
            await openNotificationContent(result.event, identity: auth.identity)
        } catch {
            guard !Task.isCancelled, notificationRevision == revision, credentials?.identity == auth.identity else { return }
            errorMessage = (error as? CloudError)?.status == 404
                ? "这条通知的内容已过期或在当前账号中不可用" : "打开通知失败：\(error.userFacingDescription)"
        }
    }
    func openNotificationContent(_ event: CloudEventDTO, identity: String) async {
        guard !Task.isCancelled, credentials?.identity == identity else { return }
        guard event.recordDeleted != true else { errorMessage="这条通知对应的记录已删除"; return }
        if event.event.hasPrefix("sms.") {
            var match = messages.first { $0.gatewayId == event.gatewayId && $0.deliveryId == event.payload.deliveryId && $0.actualLineId == event.payload.actualLineId }
            if match == nil && messages.contains(where: { $0.gatewayId == event.gatewayId && $0.deliveryId == event.payload.deliveryId }) {
                errorMessage = "该通知的短信线路与已同步内容不一致，请刷新后重试"; return
            }
            if match == nil, let delivery = event.payload.deliveryId, let line = event.payload.actualLineId,
               let peer = event.payload.peer, let body = event.payload.body, let direction = event.payload.direction,
               ["incoming", "outgoing"].contains(direction), let at = event.payload.occurredAt, at.isFinite,
               !delivery.isEmpty, !line.isEmpty, !peer.isEmpty {
                let message = SMSDTO(gatewayId: event.gatewayId, deliveryId: delivery, actualLineId: line, direction: direction, peer: peer, body: body, occurredAt: at)
                guard let owner=credentials?.owner else {return}
                let decoded=decodeSMS(message,owner)
                messages.append(decoded); match = decoded
            }
            guard let match else { errorMessage = "该通知对应的短信暂不可用"; return }
            callScreenHidden = presentedCall != nil || pendingDial != nil
            openedMessage = match; tab = 2
        } else if event.event.hasPrefix("call.") {
            guard let call = calls.first(where: { $0.gatewayId == event.gatewayId && $0.callId == event.payload.callId && $0.generation == event.payload.generation && $0.actualLineId == event.payload.actualLineId }) else {
                errorMessage = "该通知对应的通话记录暂不可用"; return
            }
            if call.state != "ended" && !call.isVoicemail {
                guard presentedCall == nil || presentedCall?.id == call.id else { errorMessage = "请先处理当前通话"; return }
                presentedCall = call; callScreenHidden = false
            } else { callScreenHidden = presentedCall != nil || pendingDial != nil; openedCall = call; tab = 0 }
        } else if event.event == "voicemail.received" {
            callScreenHidden = presentedCall != nil || pendingDial != nil
            openVoicemailInbox = true; tab = 3
            if !previewMode, let auth=credentials { voicemail.synchronize(auth:auth,gateways:gateways,newContent:true) }
            await voicemail.waitForSync()
            guard !Task.isCancelled, credentials?.identity == identity else { return }
            guard let memo = voicemail.messages.first(where: { $0.gatewayId == event.gatewayId && $0.item.id == event.payload.itemId }) else {
                errorMessage = "这条留言尚未同步完成，请保持网关在线后重试"; return
            }
            openedVoicemail = memo
        }
    }
}
