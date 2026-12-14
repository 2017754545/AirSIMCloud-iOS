import Foundation

struct ClientEventEnvelope: Decodable, Sendable {
    let v: Int
    let type: String
    let body: Body
    struct Body: Decodable, Sendable { let events: [CloudEventDTO]? }
}

/// Uses the same committed snapshots as APNs. A socket hint never authorizes a call.
@MainActor enum CloudEventChannel {
    static func run(api: CloudAPI, auth supplied: SessionCredentials, receive: @escaping @MainActor ([CloudEventDTO]) async -> Bool) async {
        var backoff = 1
        while !Task.isCancelled {
            let auth: SessionCredentials
            do { auth = try await api.credentials(for: supplied) } catch { return }
            guard !Task.isCancelled else { return }
            guard let endpoint = try? CloudAPI.socketEndpoint("client/socket") else { return }
            var request = URLRequest(url: endpoint)
            request.timeoutInterval = 15
            request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(auth.session.accountId, forHTTPHeaderField: "x-airsim-account-id")
            request.setValue(auth.session.principalId, forHTTPHeaderField: "x-airsim-principal-id")
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil; config.httpShouldSetCookies = false
            let session = URLSession(configuration: config, delegate: CloudRedirectPolicy(), delegateQueue: nil)
            let socket = session.webSocketTask(with: request)
            socket.maximumMessageSize = 524_288
            socket.resume()
            await withTaskCancellationHandler {
                do {
                    let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard case .string(let text) = message, text.utf8.count <= 524_288 else { throw CloudError.invalidResponse }
                        let envelope = try decoder.decode(ClientEventEnvelope.self, from: Data(text.utf8))
                        guard envelope.v == 2 else { throw CloudError.invalidResponse }
                        backoff = 1
                        if envelope.type == "events.batch" {
                            guard let events = envelope.body.events, !events.isEmpty, events.count <= 10,
                                  await receive(events), !Task.isCancelled else { throw CloudError.invalidResponse }
                            for event in events {
                                let ack = ClientEventAcknowledgement(id: UUID().uuidString.lowercased(), body: .init(eventId: event.eventId))
                                let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
                                let data = try encoder.encode(ack)
                                try await socket.send(.string(String(decoding: data, as: UTF8.self)))
                            }
                        }
                    }
                } catch { /* Reconnect with backoff; APNs and HTTPS synchronization remain available. */ }
            } onCancel: { socket.cancel(with: .goingAway, reason: nil); session.invalidateAndCancel() }
            socket.cancel(with: .goingAway, reason: nil); session.invalidateAndCancel()
            guard !Task.isCancelled, socket.closeCode.rawValue != 4001 else { return }
            if socket.closeCode.rawValue == 4004 { await api.eventAuthorizationEnded(auth) }
            do { try await Task.sleep(for: .seconds(backoff)) } catch { return }
            backoff = min(30, backoff * 2)
        }
    }
}
private struct ClientEventAcknowledgement: Encodable {
    let v = 2
    let type = "events.ack"
    let id: String
    let body: Body
    struct Body: Encodable { let eventId: String }
}
