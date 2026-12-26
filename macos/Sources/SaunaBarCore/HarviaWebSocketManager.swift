import Foundation

public enum HarviaPushEvent: Sendable {
    case stateUpdated(deviceId: String?, reportedJSON: String)
    case dataUpdated(deviceId: String, dataJSON: String, timestamp: String?)
    case connectionChanged(connected: Bool)
}

/// Maintains real-time AWS AppSync `graphql-ws` subscriptions for Xenio state & telemetry updates.
/// Reconnects every ~5 minutes on keep-alive (Harvia Xenio silently stops delivering pushes after ~12 min).
public actor HarviaWebSocketManager {
    private static let periodicReconnectInterval: TimeInterval = 300
    private static let maxBackoff: TimeInterval = 60

    private let api: HarviaAPIClient
    private let onEvent: @Sendable (HarviaPushEvent) async -> Void
    private var tasks: [Task<Void, Never>] = []
    private var activeConnections: Set<String> = []
    private var isRunning = false

    public init(api: HarviaAPIClient, onEvent: @escaping @Sendable (HarviaPushEvent) async -> Void) {
        self.api = api
        self.onEvent = onEvent
    }

    public func start(user: HarviaUserDetails) {
        guard !isRunning else { return }
        isRunning = true

        let configs: [(service: String, receiver: String, label: String)] = [
            ("device", user.organizationId, "device(org)"),
            ("device", user.email, "device(user)"),
            ("data", user.organizationId, "data(org)"),
            ("data", user.email, "data(user)"),
        ]

        for cfg in configs {
            let task = Task<Void, Never> { [weak self] in
                await self?.runLoop(service: cfg.service, receiver: cfg.receiver, label: cfg.label)
            }
            tasks.append(task)
        }
    }

    public func stop() {
        isRunning = false
        for task in tasks {
            task.cancel()
        }
        tasks.removeAll()
        if !activeConnections.isEmpty {
            activeConnections.removeAll()
            Task { await onEvent(.connectionChanged(connected: false)) }
        }
    }

    private func markConnected(_ label: String, connected: Bool) async {
        let wasAny = !activeConnections.isEmpty
        if connected {
            activeConnections.insert(label)
        } else {
            activeConnections.remove(label)
        }
        let isAny = !activeConnections.isEmpty
        if wasAny != isAny {
            await onEvent(.connectionChanged(connected: isAny))
        }
    }

    private func runLoop(service: String, receiver: String, label: String) async {
        var attempt = 0
        while !Task.isCancelled && isRunning {
            var periodicReconnect = false
            do {
                periodicReconnect = try await connectAndListen(service: service, receiver: receiver, label: label)
            } catch is CancellationError {
                break
            } catch {
                let text = error.localizedDescription
                if text.contains("401") || text.contains("403") || text.contains("Unauthorized") {
                    await api.invalidateTokens()
                }
            }

            await markConnected(label, connected: false)
            guard !Task.isCancelled && isRunning else { break }

            if periodicReconnect {
                attempt = 0
                continue
            }

            attempt += 1
            let delay = min(pow(2.0, Double(attempt)) + Double.random(in: 0...1), Self.maxBackoff)
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func connectAndListen(service: String, receiver: String, label: String) async throws -> Bool {
        let (url, host) = try await api.websocketURL(for: service)
        let subscriptionId = UUID().uuidString

        var request = URLRequest(url: url)
        request.setValue("graphql-ws", forHTTPHeaderField: "Sec-WebSocket-Protocol")

        let wsTask = URLSession.shared.webSocketTask(with: request)
        wsTask.resume()
        defer {
            wsTask.cancel(with: .normalClosure, reason: nil)
        }

        // Send connection_init
        try await sendJSON(["type": "connection_init"], over: wsTask)
        let connectedAt = Date()

        while !Task.isCancelled && isRunning {
            let message = try await wsTask.receive()
            let text: String
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(data: d, encoding: .utf8) ?? ""
            @unknown default: continue
            }

            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msgType = json["type"] as? String
            else {
                continue
            }

            switch msgType {
            case "connection_ack":
                let idToken = try await api.currentIDToken()
                try await sendSubscriptionStart(
                    wsTask: wsTask,
                    subscriptionId: subscriptionId,
                    service: service,
                    receiver: receiver,
                    host: host,
                    idToken: idToken
                )

            case "start_ack":
                await markConnected(label, connected: true)

            case "ka":
                if Date().timeIntervalSince(connectedAt) >= Self.periodicReconnectInterval {
                    try? await sendJSON(["id": subscriptionId, "type": "stop"], over: wsTask)
                    return true
                }

            case "data":
                await markConnected(label, connected: true)
                if let payload = json["payload"] as? [String: Any],
                   let payloadData = payload["data"] as? [String: Any] {
                    await handlePayloadData(payloadData)
                }

            case "complete":
                return false

            case "error", "connection_error":
                let desc = String(describing: json["payload"] ?? "")
                if desc.contains("Unauthorized") || desc.contains("401") || desc.contains("403") {
                    await api.invalidateTokens()
                }
                return false

            default:
                break
            }
        }
        return false
    }

    private func sendSubscriptionStart(
        wsTask: URLSessionWebSocketTask,
        subscriptionId: String,
        service: String,
        receiver: String,
        host: String,
        idToken: String
    ) async throws {
        let query: String
        if service == "data" {
            query = """
            subscription Subscription($receiver: String!) {
              onDataUpdates(receiver: $receiver) {
                item {
                  deviceId
                  timestamp
                  sessionId
                  type
                  data
                  __typename
                }
                __typename
              }
            }
            """
        } else {
            query = """
            subscription Subscription($receiver: String!) {
              onStateUpdated(receiver: $receiver) {
                desired
                reported
                timestamp
                receiver
                __typename
              }
            }
            """
        }

        let subDataObj: [String: Any] = [
            "query": query,
            "variables": ["receiver": receiver],
        ]
        let subDataBytes = try JSONSerialization.data(withJSONObject: subDataObj)
        let subDataString = String(data: subDataBytes, encoding: .utf8) ?? "{}"

        let startMsg: [String: Any] = [
            "id": subscriptionId,
            "type": "start",
            "payload": [
                "data": subDataString,
                "extensions": [
                    "authorization": [
                        "Authorization": idToken,
                        "host": host,
                        "x-amz-user-agent": "aws-amplify/2.0.5 react-native",
                    ]
                ],
            ],
        ]
        try await sendJSON(startMsg, over: wsTask)
    }

    private func handlePayloadData(_ payloadData: [String: Any]) async {
        if let stateUpdate = payloadData["onStateUpdated"] as? [String: Any],
           let reportedStr = stateUpdate["reported"] as? String {
            var deviceId: String?
            if let rawData = reportedStr.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] {
                deviceId = parsed["deviceId"] as? String
            }
            await onEvent(.stateUpdated(deviceId: deviceId, reportedJSON: reportedStr))
        }

        if let dataUpdate = payloadData["onDataUpdates"] as? [String: Any],
           let item = dataUpdate["item"] as? [String: Any],
           let deviceId = item["deviceId"] as? String,
           let dataStr = item["data"] as? String {
            await onEvent(.dataUpdated(deviceId: deviceId, dataJSON: dataStr, timestamp: item["timestamp"] as? String))
        }
    }

    private func sendJSON(_ obj: [String: Any], over wsTask: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let str = String(data: data, encoding: .utf8) else { return }
        try await wsTask.send(.string(str))
    }
}
