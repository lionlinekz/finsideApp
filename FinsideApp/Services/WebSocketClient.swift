import Foundation

@MainActor
@Observable
final class WebSocketClient {
    private var webSocketTask: URLSessionWebSocketTask?
    private var isConnected = false
    /// Соединение нужно: `connect()` вызвали и ещё не отключали.
    private var isActive = false
    private var wasConnected = false
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 10
    private var reconnectTask: Task<Void, Never>?
    /// Opaque observer token; must be removable from nonisolated `deinit`.
    nonisolated(unsafe) private var tokenObserver: NSObjectProtocol?

    var onMessage: ((ChatMessage) -> Void)?
    var onApprovalUpdate: ((ChatMessage) -> Void)?
    var onHistoryCleared: ((Int) -> Void)?
    var onTyping: ((Int, String) -> Void)?
    /// Соединение восстановлено после обрыва — пропущенное надо дочитать.
    var onReconnect: (() -> Void)?
    var onNotification: ((ChatNotificationItem) -> Void)?

    private let wsBaseURL = BackendEnvironment.chatWebSocketURL

    init() {
        tokenObserver = NotificationCenter.default.addObserver(
            forName: .finsideTokensRefreshed,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reconnectWithFreshToken()
            }
        }
    }

    deinit {
        if let tokenObserver {
            NotificationCenter.default.removeObserver(tokenObserver)
        }
    }

    /// After JWT refresh, open a new socket with the new access token.
    private func reconnectWithFreshToken() {
        guard isActive else { return }
        disconnect()
        connect()
    }

    /// Возврат в приложение: попытки могли исчерпаться, пока не было сети.
    func reconnectIfNeeded() {
        guard isActive, !isConnected else { return }
        reconnectAttempts = 0
        connect()
    }

    func connect() {
        guard let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !token.isEmpty
        else { return }
        isActive = true
        guard var components = URLComponents(string: wsBaseURL) else { return }
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = components.url else { return }

        reconnectTask?.cancel()
        reconnectTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)

        let task = URLSession.shared.webSocketTask(with: url)
        webSocketTask = task
        task.resume()
        // Счётчик попыток сбрасываем только когда сокет реально открылся (пришёл pong
        // или сообщение): resume() не значит, что рукопожатие прошло. Иначе при
        // недоступном сервере бэкофф каждый раз начинается заново и клиент
        // долбит /ws/chat/ каждые 2 секунды бесконечно.
        task.sendPing { [weak self] error in
            guard error == nil else { return }
            Task { @MainActor in
                guard let self, task === self.webSocketTask else { return }
                self.markOpen()
            }
        }
        receiveLoop(task)
    }

    private func markOpen() {
        guard !isConnected else { return }
        isConnected = true
        reconnectAttempts = 0
        if wasConnected { onReconnect?() }
        wasConnected = true
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isConnected = false
        isActive = false
    }

    /// Забыть историю соединения (сменился аккаунт).
    func reset() {
        disconnect()
        wasConnected = false
        reconnectAttempts = 0
    }

    func sendMessage(conversationId: Int, text: String) {
        let payload: [String: Any] = [
            "action": "send_message",
            "conversation_id": conversationId,
            "text": text,
        ]
        send(payload)
    }

    func sendMarkRead(conversationId: Int) {
        send(["action": "mark_read", "conversation_id": conversationId])
    }

    func sendTyping(conversationId: Int) {
        send(["action": "typing", "conversation_id": conversationId])
    }

    // MARK: - Private

    private func send(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return }
        webSocketTask?.send(.string(str)) { _ in }
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                // Колбэк от старого сокета (после disconnect()/переподключения) игнорируем,
                // иначе каждый закрытый сокет запускал бы ещё одно переподключение.
                guard let self, task === self.webSocketTask else { return }
                switch result {
                case .success(let message):
                    self.markOpen()
                    self.handleMessage(message)
                    self.receiveLoop(task)
                case .failure:
                    self.isConnected = false
                    self.webSocketTask = nil
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func handleMessage(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let text) = message,
              let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "new_message":
            if let msgData = json["message"],
               let msgJSON = try? JSONSerialization.data(withJSONObject: msgData),
               let msg = try? JSONDecoder().decode(ChatMessage.self, from: msgJSON) {
                onMessage?(msg)
            }
        case "approval_update":
            if let msgData = json["message"],
               let msgJSON = try? JSONSerialization.data(withJSONObject: msgData),
               let msg = try? JSONDecoder().decode(ChatMessage.self, from: msgJSON) {
                onApprovalUpdate?(msg)
            }
        case "history_cleared":
            if let convId = json["conversation_id"] as? Int {
                onHistoryCleared?(convId)
            } else if let num = json["conversation_id"] as? NSNumber {
                onHistoryCleared?(num.intValue)
            }
        case "typing":
            if let convId = json["conversation_id"] as? Int,
               let userName = json["user_name"] as? String {
                onTyping?(convId, userName)
            }
        case "notification_new":
            if let notifData = json["notification"],
               let notifJSON = try? JSONSerialization.data(withJSONObject: notifData),
               let notif = try? JSONDecoder().decode(ChatNotificationItem.self, from: notifJSON) {
                onNotification?(notif)
            }
        default:
            break
        }
    }

    private func scheduleReconnect() {
        guard reconnectAttempts < maxReconnectAttempts else { return }
        reconnectAttempts += 1
        let delay = min(pow(2.0, Double(reconnectAttempts)), 30.0)
        reconnectTask?.cancel()
        reconnectTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            connect()
        }
    }
}
