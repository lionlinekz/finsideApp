import Foundation

extension Notification.Name {
    /// Posted after access/refresh tokens are saved (login or refresh). WebSocket should reconnect.
    static let finsideTokensRefreshed = Notification.Name("finside.tokensRefreshed")
    /// Сервер больше не принимает refresh-токен — нужен повторный вход.
    static let finsideSessionExpired = Notification.Name("finside.sessionExpired")
    /// Сервер подтвердил покупку или продление вне экрана оплаты.
    static let finsideSubscriptionChanged = Notification.Name("finside.subscriptionChanged")
    /// Операции, остатки или согласования изменились — главной пора обновиться.
    static let finsideLedgerDidChange = Notification.Name("finside.ledgerDidChange")
}

struct AuthResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let user: UserInfo

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
    }
}

struct RefreshResponse: Codable {
    let accessToken: String
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
    }
}

struct UserInfo: Codable {
    let id: Int
    let email: String
    let firstName: String
    let lastName: String
    let brandName: String
    let phoneVerified: Bool
    let isVerified: Bool
    /// Абсолютный URL медиафайла, если аватар загружен в веб-настройках.
    let avatarURL: String?
    /// Наименование роли в тенанте (из Position), если есть.
    let jobTitle: String?
    /// Код роли в тенанте (OWNER, MANAGER, INITIATOR, …), если есть.
    let roleCode: String?
    /// Компания первой позиции, если привязана.
    let companyName: String?
    /// Состояние подписки организации. По нему решается, вести ли на экран тарифов.
    let subscription: SubscriptionInfo?
    /// Id выполненных задач обязательного онбординга — привязано к аккаунту,
    /// не к устройству, чтобы чек-лист не возвращался на новом телефоне.
    let onboardingCompletedTasks: [String]

    enum CodingKeys: String, CodingKey {
        case id, email
        case firstName = "first_name"
        case lastName = "last_name"
        case brandName = "brand_name"
        case phoneVerified = "phone_verified"
        case isVerified = "is_verified"
        case avatarURL = "avatar_url"
        case jobTitle = "job_title"
        case roleCode = "role_code"
        case companyName = "company_name"
        case subscription
        case onboardingCompletedTasks = "onboarding_completed_tasks"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        firstName = try c.decodeIfPresent(String.self, forKey: .firstName) ?? ""
        lastName = try c.decodeIfPresent(String.self, forKey: .lastName) ?? ""
        brandName = try c.decodeIfPresent(String.self, forKey: .brandName) ?? ""
        phoneVerified = try c.decodeIfPresent(Bool.self, forKey: .phoneVerified) ?? false
        isVerified = try c.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
        avatarURL = try c.decodeIfPresent(String.self, forKey: .avatarURL)
        jobTitle = try c.decodeIfPresent(String.self, forKey: .jobTitle)
        roleCode = try c.decodeIfPresent(String.self, forKey: .roleCode)
        companyName = try c.decodeIfPresent(String.self, forKey: .companyName)
        subscription = try c.decodeIfPresent(SubscriptionInfo.self, forKey: .subscription)
        onboardingCompletedTasks = try c.decodeIfPresent([String].self, forKey: .onboardingCompletedTasks) ?? []
    }

    /// Платит за подписку владелец аккаунта, а не сотрудник.
    ///
    /// У только что зарегистрированного владельца ещё нет Position, поэтому
    /// `roleCode` пустой. Сотруднику экран тарифов показывать нельзя: купить
    /// он всё равно не сможет, а вход окажется заблокирован.
    var canManageSubscription: Bool {
        let code = (roleCode ?? "").uppercased()
        return code.isEmpty || code == "OWNER"
    }

    /// Нужно ли вести пользователя на экран тарифов.
    var needsPaywall: Bool {
        (subscription?.needsPaywall ?? false) && canManageSubscription
    }

    /// Инициатор видит согласования, но не финансовые показатели компании.
    var isInitiatorRole: Bool {
        if roleCode?.uppercased() == "INITIATOR" { return true }
        return jobTitle == "Инициатор"
    }

    /// Дашборд с доходами, расходами, остатками и отчётами.
    var canViewFinancialDashboard: Bool {
        !isInitiatorRole
    }

    /// Подтверждение чужих запросов на согласование (роль управляющего/владельца).
    var canResolveApprovals: Bool {
        !isInitiatorRole
    }

    /// Календарь платежей, налогов и финансовых событий.
    var canViewFinancialCalendar: Bool {
        !isInitiatorRole
    }

    /// Раздел «Бизнес» в настройках и управление компанией.
    var canManageBusinessSettings: Bool {
        !isInitiatorRole
    }

    /// Системные каналы: импорт выписок, разметка операций.
    var canViewFinancialChats: Bool {
        !isInitiatorRole
    }
}

struct MeResponse: Codable {
    let user: UserInfo
}

struct ErrorResponse: Codable {
    let error: String
}

struct DeleteAllTransactionsResponse: Codable {
    let ok: Bool
    let deletedIncomes: Int
    let deletedPayments: Int
    let deletedStatementUploads: Int
    let deletedImportMessages: Int

    enum CodingKeys: String, CodingKey {
        case ok
        case deletedIncomes = "deleted_incomes"
        case deletedPayments = "deleted_payments"
        case deletedStatementUploads = "deleted_statement_uploads"
        case deletedImportMessages = "deleted_import_messages"
    }
}


enum APIError: LocalizedError {
    case invalidURL
    case serverError(String)
    case unauthorized
    case networkError(Error)
    /// The imported statement references an unregistered bank account.
    case needsBankAccount(ImportNeedsBankAccount)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Некорректный адрес запроса"
        case .serverError(let msg): return msg
        case .unauthorized: return "Сессия истекла. Войдите снова"
        case .networkError(let err): return Self.networkMessage(err)
        case .needsBankAccount(let info): return info.errorMessage
        }
    }

    private static func networkMessage(_ error: Error) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "Нет подключения к интернету"
        case .timedOut:
            return "Сервер не ответил вовремя. Попробуйте ещё раз"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "Не удалось связаться с сервером"
        default:
            return urlError.localizedDescription
        }
    }
}

final class APIService {
    static let shared = APIService()

    private let baseURL = BackendEnvironment.apiBaseURL

    private init() {}

    // MARK: - Login

    func login(email: String, password: String) async throws -> AuthResponse {
        KeychainService.delete(key: .accessToken)
        KeychainService.delete(key: .refreshToken)
        AppGroupTokenStore.clearAccessTokenForShareExtension()

        let normalizedEmail = email
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let body: [String: String] = ["email": normalizedEmail, "password": password]
        let data = try await post(path: "/auth/login/", body: body)
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(Self.localizedLoginError(errResp.error))
        }
        let resp: AuthResponse
        do {
            resp = try JSONDecoder().decode(AuthResponse.self, from: data)
        } catch {
            #if DEBUG
            if let raw = String(data: data, encoding: .utf8) {
                print("Login decode error. Raw response:\n\(raw.prefix(800))")
            }
            #endif
            throw APIError.serverError("Не удалось разобрать ответ сервера")
        }
        KeychainService.save(key: .accessToken, value: resp.accessToken)
        KeychainService.save(key: .refreshToken, value: resp.refreshToken)
        NotificationCenter.default.post(name: .finsideTokensRefreshed, object: nil)
        return resp
    }

    /// Читаемые сообщения для экрана входа (сервер часто отдаёт EN).
    private static func localizedLoginError(_ serverMessage: String) -> String {
        switch serverMessage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "invalid email or password":
            return "Неверный email или пароль"
        case "email not verified":
            return "Email не подтверждён. Проверьте почту или обратитесь к владельцу"
        case "email and password are required":
            return "Укажите email и пароль"
        default:
            return serverMessage
        }
    }

    // MARK: - Refresh

    /// Несколько запросов могут получить 401 одновременно — обновляем токен один раз на всех.
    private var refreshTask: Task<RefreshResponse, Error>?

    @discardableResult
    func refreshTokens() async throws -> RefreshResponse {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> RefreshResponse {
        guard let raw = KeychainService.read(key: .refreshToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            throw APIError.unauthorized
        }
        let body: [String: String] = ["refresh_token": raw]
        let result: Result<Data, Error>
        do {
            result = .success(try await post(path: "/auth/refresh/", body: body))
        } catch {
            result = .failure(error)
        }
        // Пока шёл запрос, могли выйти или войти под другим аккаунтом.
        guard KeychainService.read(key: .refreshToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines) == raw
        else { throw APIError.unauthorized }

        switch result {
        case .failure(let error):
            if let api = error as? APIError, case .unauthorized = api {
                NotificationCenter.default.post(name: .finsideSessionExpired, object: nil)
            }
            throw error
        case .success(let data):
            let resp = try JSONDecoder().decode(RefreshResponse.self, from: data)
            KeychainService.save(key: .accessToken, value: resp.accessToken)
            KeychainService.save(key: .refreshToken, value: resp.refreshToken)
            NotificationCenter.default.post(name: .finsideTokensRefreshed, object: nil)
            return resp
        }
    }

    // MARK: - Me

    func me() async throws -> UserInfo {
        let data = try await get(path: "/auth/me/")
        let resp = try JSONDecoder().decode(MeResponse.self, from: data)
        return resp.user
    }

    /// Отмечает задачу обязательного онбординга выполненной. Привязано к
    /// аккаунту на сервере, не к устройству.
    @discardableResult
    func completeOnboardingTask(id: String) async throws -> UserInfo {
        let data = try await postAuthJSONChecked(
            path: "/auth/onboarding/complete/",
            json: ["task_id": id]
        )
        let resp = try JSONDecoder().decode(MeResponse.self, from: data)
        return resp.user
    }

    /// Задача онбординга «кто ты»: имя, фамилия, телефон и опциональное селфи.
    @discardableResult
    func updateProfile(
        firstName: String,
        lastName: String,
        phone: String,
        selfie: (data: Data, fileName: String, mimeType: String)?
    ) async throws -> UserInfo {
        let data = try await uploadProfileForm(
            path: "/auth/profile/",
            fields: ["first_name": firstName, "last_name": lastName, "phone": phone],
            file: selfie.map { (field: "selfie", data: $0.data, fileName: $0.fileName, mimeType: $0.mimeType) }
        )
        let resp = try JSONDecoder().decode(MeResponse.self, from: data)
        return resp.user
    }

    // MARK: - Dashboard

    func dashboard(period: String, date: String? = nil) async throws -> DashboardResponse {
        var path = "/dashboard/?period=\(period)"
        if let date { path += "&date=\(date)" }
        let data = try await get(path: path)

        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }

        do {
            return try JSONDecoder().decode(DashboardResponse.self, from: data)
        } catch {
            #if DEBUG
            if let raw = String(data: data, encoding: .utf8) {
                print("Dashboard decode error. Raw response:\n\(raw.prefix(500))")
            }
            #endif
            throw error
        }
    }

    // MARK: - Dashboard ledger (drill-down)

    func dashboardIncomeLines(
        period: String,
        date: String?,
        offset: Int = 0,
        limit: Int = 50,
        paymentMethod: String? = nil,
        paymentBank: String? = nil,
        cashScope: String? = nil
    ) async throws -> LedgerLinesResponse {
        var path = "/dashboard/income-lines/?period=\(period)&offset=\(offset)&limit=\(limit)"
        if let date { path += "&date=\(date)" }
        if let paymentMethod, !paymentMethod.isEmpty {
            path += "&payment_method=\(paymentMethod.forURLQuery)"
        }
        if let paymentBank, !paymentBank.isEmpty {
            path += "&payment_bank=\(paymentBank.forURLQuery)"
        }
        if let cashScope, !cashScope.isEmpty {
            path += "&cash_scope=\(cashScope.forURLQuery)"
        }
        let data = try await get(path: path)
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(LedgerLinesResponse.self, from: data)
    }

    func dashboardSalesLines(
        period: String,
        date: String?,
        profileId: Int?,
        pointId: Int?,
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> LedgerLinesResponse {
        var path =
            "/dashboard/sales-lines/?period=\(period)&offset=\(offset)&limit=\(limit)"
        if let date { path += "&date=\(date)" }
        if let profileId { path += "&profile_id=\(profileId)" }
        if let pointId { path += "&point_id=\(pointId)" }
        let data = try await get(path: path)
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(LedgerLinesResponse.self, from: data)
    }

    func dashboardExpenseLines(
        period: String,
        date: String?,
        categoryId: Int? = nil,
        personalMoney: Bool? = nil,
        bankStatementUploadId: Int? = nil,
        paymentBank: String? = nil,
        cashOnly: Bool = false,
        branchId: Int? = nil,
        branchNone: Bool = false,
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> LedgerLinesResponse {
        var path =
            "/dashboard/expense-lines/?period=\(period)&offset=\(offset)&limit=\(limit)"
        if let date { path += "&date=\(date)" }
        if let categoryId { path += "&category_id=\(categoryId)" }
        if let personalMoney { path += "&personal_money=\(personalMoney ? "true" : "false")" }
        if let bankStatementUploadId { path += "&bank_statement_upload_id=\(bankStatementUploadId)" }
        if let paymentBank, !paymentBank.isEmpty { path += "&payment_bank=\(paymentBank.forURLQuery)" }
        if cashOnly { path += "&cash_only=true" }
        if let branchId { path += "&branch_id=\(branchId)" }
        else if branchNone { path += "&branch_id=none" }
        let data = try await get(path: path)
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(LedgerLinesResponse.self, from: data)
    }

    // MARK: - Chat

    func chatConversations() async throws -> [Conversation] {
        let data = try await get(path: "/chat/conversations/")
        return try JSONDecoder().decode(ConversationsResponse.self, from: data).conversations
    }

    func chatMessages(conversationId: Int, before: Int? = nil, limit: Int = 50) async throws -> MessagesResponse {
        var path = "/chat/conversations/\(conversationId)/messages/?limit=\(limit)"
        if let before { path += "&before=\(before)" }
        let data = try await get(path: path)
        return try JSONDecoder().decode(MessagesResponse.self, from: data)
    }

    func sendChatMessage(conversationId: Int, text: String) async throws -> ChatMessage {
        let body: [String: String] = ["text": text, "message_type": "text"]
        let data = try await postAuthJSONChecked(path: "/chat/conversations/\(conversationId)/messages/send/", json: body)
        return try JSONDecoder().decode(SingleMessageResponse.self, from: data).message
    }

    func createConversation(kind: String, title: String, participantIds: [Int]) async throws -> Conversation {
        let body: [String: Any] = ["kind": kind, "title": title, "participant_ids": participantIds]
        let data = try await postAuthJSONChecked(path: "/chat/conversations/create/", json: body)
        return try JSONDecoder().decode(SingleConversationResponse.self, from: data).conversation
    }

    // MARK: - Жалобы и блокировки

    func reportMessage(id: Int, reason: ReportReason) async throws {
        _ = try await postAuthJSONChecked(
            path: "/chat/messages/\(id)/report/",
            json: ["reason": reason.rawValue]
        )
    }

    func blockUser(id: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/chat/users/\(id)/block/", json: [:])
    }

    func unblockUser(id: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/chat/users/\(id)/unblock/", json: [:])
    }

    func blockedUsers() async throws -> [BlockedUser] {
        let data = try await get(path: "/chat/blocked/")
        return try JSONDecoder().decode(BlockedUsersResponse.self, from: data).blocked
    }

    func markConversationRead(conversationId: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/chat/conversations/\(conversationId)/read/", json: [:])
    }

    /// Удаляет все сообщения в канале на сервере (для всех участников).
    func clearConversationHistory(conversationId: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/chat/conversations/\(conversationId)/clear/", json: [:])
    }

    /// Отправить одно или несколько изображений (multipart) с опциональной подписью.
    func sendChatImages(
        conversationId: Int,
        images: [(data: Data, fileName: String, mimeType: String)],
        caption: String
    ) async throws -> ChatMessage {
        let data = try await uploadChatImages(
            path: "/chat/conversations/\(conversationId)/messages/image/",
            images: images,
            caption: caption
        )
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(SingleMessageResponse.self, from: data).message
    }

    /// Список контактов (команда + другие пользователи, с кем уже была переписка).
    func chatContacts(query: String = "") async throws -> ChatContactsResponse {
        var path = "/chat/contacts/"
        if !query.isEmpty {
            path += "?q=\(query.forURLQuery)"
        }
        let data = try await get(path: path)
        return try JSONDecoder().decode(ChatContactsResponse.self, from: data)
    }

    /// Открыть или создать 1-1 личный чат с пользователем.
    func openDirectChat(userId: Int) async throws -> DirectChatOpenResponse {
        let data = try await postAuthJSONChecked(
            path: "/chat/direct/open/",
            json: ["user_id": userId]
        )
        return try JSONDecoder().decode(DirectChatOpenResponse.self, from: data)
    }

    func approveMessage(messageId: Int) async throws -> ChatMessage {
        let data = try await postAuthJSONChecked(path: "/chat/messages/\(messageId)/approve/", json: [:])
        return try decodeChatMessageResponse(data)
    }

    func rejectMessage(messageId: Int) async throws -> ChatMessage {
        let data = try await postAuthJSONChecked(path: "/chat/messages/\(messageId)/reject/", json: [:])
        return try decodeChatMessageResponse(data)
    }

    func approveInvoice(invoiceId: Int, tenantSchema: String?) async throws {
        var body: [String: String] = [:]
        if let tenantSchema, !tenantSchema.isEmpty {
            body["tenant_schema"] = tenantSchema
        }
        _ = try await postAuthJSONChecked(path: "/invoices/\(invoiceId)/approve/", json: body)
    }

    func rejectInvoice(invoiceId: Int, tenantSchema: String?) async throws {
        var body: [String: String] = [:]
        if let tenantSchema, !tenantSchema.isEmpty {
            body["tenant_schema"] = tenantSchema
        }
        _ = try await postAuthJSONChecked(path: "/invoices/\(invoiceId)/reject/", json: body)
    }

    func markMoneySent(messageId: Int) async throws -> ChatMessage {
        let data = try await postAuthJSONChecked(
            path: "/chat/messages/\(messageId)/mark-money-sent/",
            json: [:]
        )
        return try decodeChatMessageResponse(data)
    }

    /// Прикрепить PDF-квитанцию Kaspi к согласованному запросу (только инициатор).
    func attachApprovalReceipt(messageId: Int, fileData: Data, fileName: String) async throws -> ChatMessage {
        let data = try await uploadMultipart(
            path: "/chat/messages/\(messageId)/attach-receipt/",
            fileData: fileData,
            fileName: fileName,
            mimeType: "application/pdf"
        )
        return try JSONDecoder().decode(ApprovalReceiptAttachResponse.self, from: data).message
    }

    func pendingApprovals() async throws -> [PendingApprovalItem] {
        let data = try await get(path: "/chat/pending-approvals/")
        return try JSONDecoder().decode(PendingApprovalsResponse.self, from: data).pendingApprovals
    }

    /// Статистика согласований за период (fallback, если поле нет в `/dashboard/`).
    func approvalStats(period: String, date: String? = nil) async throws -> DashboardApprovalStats {
        var path = "/chat/approval-stats/?period=\(period)"
        if let date { path += "&date=\(date)" }
        let data = try await get(path: path)
        return try JSONDecoder().decode(DashboardApprovalStatsResponse.self, from: data).approvalStats
    }

    // MARK: - Device push tokens (APNs / FCM)

    /// Передать серверу device-token, чтобы он смог слать APNs/FCM push.
    /// Безопасно вызывать многократно — backend делает upsert.
    func registerDeviceToken(
        token: String,
        platform: String = "ios",
        bundleId: String,
        environment: String
    ) async throws {
        let body: [String: Any] = [
            "token": token,
            "platform": platform,
            "bundle_id": bundleId,
            "environment": environment,
        ]
        _ = try await postAuthJSONChecked(path: "/devices/register/", json: body)
    }

    /// Удалить device-token при выходе. Токен доступа передаётся явно: к моменту
    /// запроса локальная сессия уже очищена.
    func unregisterDeviceToken(token: String, accessToken: String) async throws {
        guard let url = URL(string: baseURL + "/devices/unregister/") else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["token": token])
        _ = try await URLSession.shared.data(for: request)
    }

    /// Создать новый запрос на согласование. Сервер:
    /// — найдёт или создаст internal-чат инициатора с управляющими/владельцами;
    /// — опубликует в нём сообщение типа `approval_request` со статусом `pending`;
    /// — разошлёт каждому согласующему уведомление.
    func createApprovalRequest(_ body: CreateApprovalRequestBody) async throws -> ApprovalRequestCreateResponse {
        var payload: [String: Any] = [:]
        if let amount = body.amount, !amount.isEmpty {
            payload["amount"] = amount
        }
        if let currency = body.currency, !currency.isEmpty {
            payload["currency"] = currency
        }
        if let detail = body.detail, !detail.isEmpty {
            payload["description"] = detail
        }

        var json: [String: Any] = [
            "text": body.text,
            "payload": payload,
        ]
        if !body.approverUserIds.isEmpty {
            json["approver_user_ids"] = body.approverUserIds
        }
        if let conversationId = body.conversationId {
            json["conversation_id"] = conversationId
        }
        let data = try await postAuthJSONChecked(
            path: "/chat/approval-requests/create/",
            json: json
        )
        return try JSONDecoder().decode(ApprovalRequestCreateResponse.self, from: data)
    }

    /// `needs_bank_account` в теле ошибки (IBAN не зарегистрирован) уже
    /// распознаётся и пробрасывается как `APIError.needsBankAccount` внутри
    /// `uploadMultipart` — отдельной проверки здесь не нужно.
    func uploadStatement(fileData: Data, fileName: String) async throws -> ImportStatementResponse {
        let data = try await uploadMultipart(path: "/chat/import-statement/", fileData: fileData, fileName: fileName)
        return try JSONDecoder().decode(ImportStatementResponse.self, from: data)
    }

    // MARK: - Calendar

    func calendarEvents(month: Int, year: Int) async throws -> CalendarEventsResponse {
        let data = try await get(path: "/calendar/events/?month=\(month)&year=\(year)")
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(CalendarEventsResponse.self, from: data)
    }

    func toggleCalendarEvent(eventId: Int) async throws -> CalendarEvent {
        let data = try await postAuthJSONChecked(path: "/calendar/events/\(eventId)/toggle/", json: [:])
        return try JSONDecoder().decode(ToggleEventResponse.self, from: data).event
    }

    // MARK: - Плановый платёж: создание

    /// `date`/`endDate` в формате YYYY-MM-DD. `endDate` обязателен, если `isRecurring`.
    /// Повтор — только ежемесячный (см. бэкенд).
    @discardableResult
    func addPlannedPayment(
        amount: String,
        date: String,
        description: String,
        categoryId: Int?,
        subcategoryId: Int?,
        isRecurring: Bool,
        endDate: String?
    ) async throws -> CalendarEvent {
        var json: [String: Any] = [
            "amount": amount,
            "date": date,
            "description": description,
            "is_recurring": isRecurring,
        ]
        if let categoryId { json["category_id"] = categoryId }
        if let subcategoryId { json["subcategory_id"] = subcategoryId }
        if let endDate { json["end_date"] = endDate }

        let data = try await postAuthJSONChecked(path: "/calendar/planned-payments/add/", json: json)
        return try JSONDecoder().decode(ToggleEventResponse.self, from: data).event
    }

    // MARK: - Плановый платёж: редактирование

    /// `scope`: "this" — только эта запись, "following" — эта и все последующие серии.
    func updatePlannedPaymentAmount(id: Int, amount: String, scope: String) async throws -> CalendarEvent {
        let data = try await postAuthJSONChecked(
            path: "/calendar/planned-payments/\(id)/amount/",
            json: ["amount": amount, "scope": scope]
        )
        return try JSONDecoder().decode(ToggleEventResponse.self, from: data).event
    }

    /// `date` в формате YYYY-MM-DD. `scope` как у `updatePlannedPaymentAmount`.
    func updatePlannedPaymentDate(id: Int, date: String, scope: String) async throws -> CalendarEvent {
        let data = try await postAuthJSONChecked(
            path: "/calendar/planned-payments/\(id)/date/",
            json: ["date": date, "scope": scope]
        )
        return try JSONDecoder().decode(ToggleEventResponse.self, from: data).event
    }

    /// Неразобранные транзакции из выписки рядом по дате — для ручного сопоставления.
    func plannedPaymentMatchCandidates(id: Int) async throws -> [PlannedPaymentCandidate] {
        let data = try await get(path: "/calendar/planned-payments/\(id)/match-candidates/")
        if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           !errResp.error.isEmpty {
            throw APIError.serverError(errResp.error)
        }
        return try JSONDecoder().decode(PlannedPaymentCandidatesResponse.self, from: data).candidates
    }

    /// Закрыть плановый платёж уже импортированной транзакцией из выписки.
    func confirmPlannedPayment(id: Int, withTransactionId paymentId: Int) async throws -> CalendarEvent {
        let data = try await postAuthJSONChecked(
            path: "/calendar/planned-payments/\(id)/confirm-transaction/",
            json: ["payment_id": paymentId]
        )
        return try JSONDecoder().decode(ToggleEventResponse.self, from: data).event
    }

    /// Закрыть плановый платёж квитанцией (PDF Kaspi) — сервер сам распознаёт сумму.
    func confirmPlannedPayment(
        id: Int,
        withReceiptData data: Data,
        fileName: String,
        mimeType: String
    ) async throws -> CalendarEvent {
        let responseData = try await uploadProfileForm(
            path: "/calendar/planned-payments/\(id)/confirm-receipt/",
            fields: [:],
            file: (field: "file", data: data, fileName: fileName, mimeType: mimeType)
        )
        return try JSONDecoder().decode(ToggleEventResponse.self, from: responseData).event
    }

    // MARK: - Team / employees (настройки → пользователи)

    func teamSnapshot() async throws -> TeamSnapshot {
        let data = try await get(path: "/team/")
        return try JSONDecoder().decode(TeamSnapshot.self, from: data)
    }

    func teamAvailableProfiles(companyId: Int) async throws -> [AvailableProfileRow] {
        let data = try await get(path: "/team/companies/\(companyId)/available-profiles/")
        return try JSONDecoder().decode(TeamAvailableProfilesResponse.self, from: data).profiles
    }

    func teamCreateEmployee(
        companyId: Int,
        roleId: Int,
        email: String,
        firstName: String,
        lastName: String,
        phone: String,
        telegramId: String,
        pointIds: [Int]
    ) async throws {
        let body: [String: Any] = [
            "company_id": companyId,
            "role_id": roleId,
            "email": email,
            "first_name": firstName,
            "last_name": lastName,
            "phone": phone,
            "telegram_id": telegramId,
            "point_ids": pointIds,
        ]
        let data = try await postAuthJSONChecked(path: "/team/employees/new/", json: body)
        _ = try JSONDecoder().decode(TeamOkResponse.self, from: data)
    }

    func teamAttachEmployee(
        companyId: Int,
        roleId: Int,
        profileId: Int,
        pointIds: [Int]
    ) async throws {
        let body: [String: Any] = [
            "company_id": companyId,
            "role_id": roleId,
            "profile_id": profileId,
            "point_ids": pointIds,
        ]
        let data = try await postAuthJSONChecked(path: "/team/employees/attach/", json: body)
        _ = try JSONDecoder().decode(TeamOkResponse.self, from: data)
    }

    // MARK: - Bank Accounts (настройки → банковские счета)

    func bankAccounts() async throws -> [BankAccountItem] {
        let data = try await get(path: "/bank-accounts/")
        return try JSONDecoder().decode(BankAccountsResponse.self, from: data).accounts
    }

    func banksList() async throws -> BanksListResponse {
        let data = try await get(path: "/bank-accounts/banks/")
        return try JSONDecoder().decode(BanksListResponse.self, from: data)
    }

    func addBankAccount(bankId: Int, iban: String, statementFrequency: String) async throws -> BankAccountItem {
        let body: [String: Any] = [
            "bank_id": bankId,
            "iban": iban,
            "statement_frequency": statementFrequency,
        ]
        let data = try await postAuthJSONChecked(path: "/bank-accounts/add/", json: body)
        return try JSONDecoder().decode(BankAccountAddResponse.self, from: data).account
    }

    func deleteBankAccount(id: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/bank-accounts/\(id)/delete/", json: [:])
    }

    // MARK: - Cash registers (наличные в кассах точек)

    func cashRegisters() async throws -> CashRegistersResponse {
        let data = try await get(path: "/cash-balances/")
        return try JSONDecoder().decode(CashRegistersResponse.self, from: data)
    }

    /// Внести/обновить остаток кассы. `pointId == nil` — общая касса.
    /// `date` в формате YYYY-MM-DD; nil — сегодня (определит сервер).
    @discardableResult
    func saveCashBalance(pointId: Int?, amount: Int, date: String? = nil) async throws -> CashRegister {
        var body: [String: Any] = ["amount": amount]
        if let pointId { body["point_id"] = pointId }
        if let date, !date.isEmpty { body["date"] = date }
        let data = try await postAuthJSONChecked(path: "/cash-balances/save/", json: body)
        return try JSONDecoder().decode(CashBalanceSaveResponse.self, from: data).register
    }

    // MARK: - Branches (настройки → филиалы)

    func branches() async throws -> [BranchCompany] {
        let data = try await get(path: "/branches/")
        return try JSONDecoder().decode(BranchesResponse.self, from: data).companies
    }

    /// Подсказка имени/адреса по ИИН/БИН из открытого реестра — задача онбординга «компания».
    func binLookup(bin: String) async throws -> BinLookupResult {
        let data = try await postAuthJSONChecked(path: "/branches/bin-lookup/", json: ["bin": bin])
        return try JSONDecoder().decode(BinLookupResult.self, from: data)
    }

    /// Логотип компании грузится отдельно от `addCompany`: та отправляет JSON,
    /// а файл — только multipart.
    func uploadCompanyLogo(
        companyId: Int,
        data: Data,
        fileName: String,
        mimeType: String
    ) async throws {
        _ = try await uploadProfileForm(
            path: "/branches/companies/\(companyId)/logo/",
            fields: [:],
            file: (field: "logo", data: data, fileName: fileName, mimeType: mimeType)
        )
    }

    func addCompany(
        name: String,
        bin: String,
        companyType: String,
        direction: String,
        taxMode: String,
        address: String
    ) async throws -> BranchCompany {
        let body: [String: Any] = [
            "name": name,
            "bin": bin,
            "company_type": companyType,
            "direction": direction,
            "tax_mode": taxMode,
            "address": address,
        ]
        let data = try await postAuthJSONChecked(path: "/branches/companies/add/", json: body)
        return try JSONDecoder().decode(CompanyAddResponse.self, from: data).company
    }

    func editCompany(
        id: Int,
        name: String,
        direction: String,
        taxMode: String,
        bin: String? = nil
    ) async throws -> BranchCompany {
        var body: [String: Any] = [
            "name": name,
            "direction": direction,
            "tax_mode": taxMode,
        ]
        if let bin {
            body["bin"] = bin
        }
        let data = try await postAuthJSONChecked(path: "/branches/companies/\(id)/edit/", json: body)
        struct Resp: Codable { let ok: Bool; let company: BranchCompany }
        return try JSONDecoder().decode(Resp.self, from: data).company
    }

    func editPoint(id: Int, address: String) async throws -> BranchPoint {
        let body: [String: Any] = ["address": address]
        let data = try await postAuthJSONChecked(path: "/branches/points/\(id)/edit/", json: body)
        return try JSONDecoder().decode(PointEditResponse.self, from: data).point
    }

    func addPoint(companyId: Int, address: String) async throws -> BranchPoint {
        let body: [String: Any] = [
            "company_id": companyId,
            "address": address,
        ]
        let data = try await postAuthJSONChecked(path: "/branches/points/add/", json: body)
        return try JSONDecoder().decode(PointAddResponse.self, from: data).point
    }

    func deletePoint(id: Int) async throws {
        _ = try await postAuthJSONChecked(path: "/branches/points/\(id)/delete/", json: [:])
    }

    // MARK: - Categories (настройки → категории)

    func categories(type: CategoryType? = nil) async throws -> CategoriesResponse {
        var path = "/categories/"
        if let type {
            path += "?type=\(type.rawValue)"
        }
        let data = try await get(path: path)
        return try JSONDecoder().decode(CategoriesResponse.self, from: data)
    }

    func addCategory(name: String, type: CategoryType) async throws -> CategoryItem {
        let body: [String: Any] = [
            "name": name,
            "type": type.rawValue,
        ]
        let data = try await postAuthJSONChecked(path: "/categories/add/", json: body)
        return try JSONDecoder().decode(CategoryAddResponse.self, from: data).category
    }

    func addSubcategory(categoryId: Int, name: String) async throws -> SubcategoryItem {
        let body: [String: Any] = [
            "category_id": categoryId,
            "name": name,
        ]
        let data = try await postAuthJSONChecked(path: "/categories/subcategories/add/", json: body)
        return try JSONDecoder().decode(SubcategoryAddResponse.self, from: data).subcategory
    }

    // MARK: - Reconciliation / categorization

    func uncategorizedTransactions(
        uploadId: Int? = nil,
        iban: String? = nil,
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> UncategorizedListResponse {
        var parts = ["limit=\(limit)", "offset=\(offset)"]
        if let uploadId {
            parts.append("upload_id=\(uploadId)")
        }
        if let iban, !iban.isEmpty {
            parts.append("iban=\(iban.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? iban)")
        }
        let path = "/reconciliation/uncategorized/?" + parts.joined(separator: "&")
        let data = try await get(path: path)
        return try JSONDecoder().decode(UncategorizedListResponse.self, from: data)
    }

    func assignPaymentCategory(
        itemId: Int,
        categoryId: Int,
        subcategoryId: Int?
    ) async throws -> AssignCategoryResponse {
        var body: [String: Any] = [
            "item_id": itemId,
            "category_id": categoryId,
        ]
        if let subcategoryId {
            body["subcategory_id"] = subcategoryId
        }
        let data = try await postAuthJSONChecked(
            path: "/reconciliation/assign-payment-category/",
            json: body
        )
        return try JSONDecoder().decode(AssignCategoryResponse.self, from: data)
    }

    func assignIncomeCategory(
        incomeId: Int,
        categoryId: Int,
        subcategoryId: Int?
    ) async throws -> AssignCategoryResponse {
        var body: [String: Any] = [
            "income_id": incomeId,
            "category_id": categoryId,
        ]
        if let subcategoryId {
            body["subcategory_id"] = subcategoryId
        }
        let data = try await postAuthJSONChecked(
            path: "/reconciliation/assign-income-category/",
            json: body
        )
        return try JSONDecoder().decode(AssignCategoryResponse.self, from: data)
    }

    func similarCategorySuggestions(
        itemType: String,
        itemId: Int,
        uploadId: Int?
    ) async throws -> SimilarCategorySuggestions {
        var path = "/reconciliation/similar-suggestions/?item_type=\(itemType)&item_id=\(itemId)"
        if let uploadId {
            path += "&upload_id=\(uploadId)"
        }
        let data = try await get(path: path)
        return try JSONDecoder().decode(SimilarCategorySuggestions.self, from: data)
    }

    func bulkApplyCategory(
        uploadId: Int,
        direction: String,
        referenceId: Int,
        categoryId: Int,
        subcategoryId: Int?
    ) async throws -> BulkApplyCategoryResponse {
        var body: [String: Any] = [
            "upload_id": uploadId,
            "direction": direction,
            "reference_id": referenceId,
            "category_id": categoryId,
        ]
        if let subcategoryId {
            body["subcategory_id"] = subcategoryId
        }
        let data = try await postAuthJSONChecked(
            path: "/reconciliation/bulk-apply-category/",
            json: body
        )
        return try JSONDecoder().decode(BulkApplyCategoryResponse.self, from: data)
    }

    func createTextAutocatRule(
        itemType: String,
        itemId: Int,
        matchSubstring: String,
        categoryId: Int,
        subcategoryId: Int?
    ) async throws -> CreateTextAutocatRuleResponse {
        var body: [String: Any] = [
            "item_type": itemType,
            "item_id": itemId,
            "match_substring": matchSubstring,
            "category_id": categoryId,
        ]
        if let subcategoryId {
            body["subcategory_id"] = subcategoryId
        }
        let data = try await postAuthJSONChecked(
            path: "/reconciliation/create-text-autocat-rule/",
            json: body
        )
        return try JSONDecoder().decode(CreateTextAutocatRuleResponse.self, from: data)
    }

    func automationRules() async throws -> AutomationRulesResponse {
        let data = try await get(path: "/reconciliation/automation-rules/")
        return try JSONDecoder().decode(AutomationRulesResponse.self, from: data)
    }

    func updateAutomationRule(
        kind: String,
        id: Int,
        matchDescription: String? = nil,
        matchAmount: String? = nil,
        matchSubstring: String? = nil,
        categoryId: Int? = nil,
        subcategoryId: Int? = nil
    ) async throws -> AutomationRuleMutationResponse {
        var body: [String: Any] = [
            "kind": kind,
            "id": id,
        ]
        if let matchDescription { body["match_description"] = matchDescription }
        if let matchAmount { body["match_amount"] = matchAmount }
        if let matchSubstring { body["match_substring"] = matchSubstring }
        if let categoryId { body["category_id"] = categoryId }
        if let subcategoryId { body["subcategory_id"] = subcategoryId }
        let data = try await postAuthJSONChecked(
            path: "/reconciliation/automation-rules/update/",
            json: body
        )
        return try JSONDecoder().decode(AutomationRuleMutationResponse.self, from: data)
    }

    func deleteAutomationRule(kind: String, id: Int) async throws {
        let body: [String: Any] = [
            "kind": kind,
            "id": id,
        ]
        _ = try await postAuthJSONChecked(
            path: "/reconciliation/automation-rules/delete/",
            json: body
        )
    }

    // MARK: - Manual expenses (dashboard)

    func addExpense(
        amount: Double,
        description: String?,
        date: Date,
        categoryId: Int?,
        subcategoryId: Int?,
        isPersonalMoney: Bool,
        paymentBank: String?
    ) async throws -> ExpenseAddResponse {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = .current
        dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var body: [String: Any] = [
            "amount": amount,
            "date": dateFormatter.string(from: date),
            "is_personal_money": isPersonalMoney,
        ]
        if let description, !description.isEmpty {
            body["description"] = description
        }
        if let categoryId {
            body["category_id"] = categoryId
        }
        if let subcategoryId {
            body["subcategory_id"] = subcategoryId
        }
        if let paymentBank, !paymentBank.isEmpty {
            body["payment_bank"] = paymentBank
        }
        let data = try await postAuthJSONChecked(path: "/expenses/add/", json: body)
        return try JSONDecoder().decode(ExpenseAddResponse.self, from: data)
    }

    // MARK: - Support / maintenance

    func deleteAllTransactionsConfirmed() async throws -> DeleteAllTransactionsResponse {
        let data = try await postAuthJSONChecked(
            path: "/support/delete-all-transactions/",
            json: ["confirm": true]
        )
        return try JSONDecoder().decode(DeleteAllTransactionsResponse.self, from: data)
    }

    // MARK: - Account

    /// Безвозвратно удаляет аккаунт текущего пользователя на сервере (App Store 5.1.1(v)).
    func deleteAccount() async throws {
        _ = try await postAuthJSONChecked(path: "/auth/delete-account/", json: ["confirm": true])
    }

    // MARK: - Networking

    private func post(path: String, body: [String: String]) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                if path.hasPrefix("/auth/refresh/"), http.statusCode == 401 {
                    throw APIError.unauthorized
                }
                if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                   !errResp.error.isEmpty {
                    let msg = path.hasPrefix("/auth/login/")
                        ? Self.localizedLoginError(errResp.error)
                        : errResp.error
                    throw APIError.serverError(msg)
                }
                if http.statusCode == 401 {
                    throw APIError.unauthorized
                }
                throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func decodeChatMessageResponse(_ data: Data) throws -> ChatMessage {
        do {
            return try JSONDecoder().decode(SingleMessageResponse.self, from: data).message
        } catch {
            if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
               !errResp.error.isEmpty {
                throw APIError.serverError(errResp.error)
            }
            throw error
        }
    }

    /// POST with JSON body; treats non-2xx like `get` (decode `ErrorResponse` when possible).
    private func postAuthJSONChecked(path: String, json: [String: Any], isRetry: Bool = false) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if !isRetry {
                        _ = try await refreshTokens()
                        return try await postAuthJSONChecked(path: path, json: json, isRetry: true)
                    }
                    throw APIError.unauthorized
                }
                if !(200...299).contains(http.statusCode) {
                    if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                       !errResp.error.isEmpty {
                        throw APIError.serverError(errResp.error)
                    }
                    throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
                }
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func uploadChatImages(
        path: String,
        images: [(data: Data, fileName: String, mimeType: String)],
        caption: String,
        isRetry: Bool = false
    ) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        let boundary = UUID().uuidString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()

        if !caption.isEmpty {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"caption\"\r\n\r\n".data(using: .utf8)!)
            body.append(caption.data(using: .utf8) ?? Data())
            body.append("\r\n".data(using: .utf8)!)
        }

        for (idx, img) in images.enumerated() {
            let field = idx == 0 ? "file" : "file\(idx + 1)"
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append(
                "Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(img.fileName)\"\r\n"
                    .data(using: .utf8)!
            )
            body.append("Content-Type: \(img.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(img.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if !isRetry {
                        _ = try await refreshTokens()
                        return try await uploadChatImages(
                            path: path, images: images, caption: caption, isRetry: true
                        )
                    }
                    throw APIError.unauthorized
                }
                if !(200...299).contains(http.statusCode) {
                    if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                       !errResp.error.isEmpty {
                        throw APIError.serverError(errResp.error)
                    }
                    throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
                }
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func uploadMultipart(
        path: String,
        fileData: Data,
        fileName: String,
        mimeType: String = "text/plain",
        isRetry: Bool = false
    ) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        let boundary = UUID().uuidString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // Импорт выписки разбирает и сохраняет записи построчно на сервере —
        // на крупной выписке это легко дольше дефолтных 60с. Таймаут только
        // у запроса, не у фоновой загрузки файла, так что это безопасно и
        // для короткой квитанции с /attach-receipt/.
        request.timeoutInterval = 180
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if !isRetry {
                        _ = try await refreshTokens()
                        return try await uploadMultipart(
                            path: path,
                            fileData: fileData,
                            fileName: fileName,
                            mimeType: mimeType,
                            isRetry: true
                        )
                    }
                    throw APIError.unauthorized
                }
                if !(200...299).contains(http.statusCode) {
                    // Импорт выписки кодирует «счёт не зарегистрирован» доп. полями
                    // в том же JSON тела ошибки — распознаём их здесь, иначе
                    // вызывающая сторона видит только обобщённый `.serverError`
                    // и не может предложить завести счёт прямо в приложении.
                    if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       json["needs_bank_account"] as? Bool == true {
                        let info = ImportNeedsBankAccount(
                            iban: json["iban"] as? String ?? "",
                            guessedBankCode: json["guessed_bank_code"] as? String ?? "",
                            guessedBankId: json["guessed_bank_id"] as? Int,
                            errorMessage: json["error"] as? String ?? "Банковский счёт не зарегистрирован"
                        )
                        throw APIError.needsBankAccount(info)
                    }
                    if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                       !errResp.error.isEmpty {
                        throw APIError.serverError(errResp.error)
                    }
                    throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
                }
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }

    /// Текстовые поля формы плюс не более одного файла — ровно то, что нужно
    /// для «кто ты» в онбординге. Отдельно от `uploadMultipart`: там один файл
    /// без текстовых полей, здесь наоборот текст в основе, файл опционален.
    private func uploadProfileForm(
        path: String,
        fields: [String: String],
        file: (field: String, data: Data, fileName: String, mimeType: String)?,
        isRetry: Bool = false
    ) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        let boundary = UUID().uuidString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (name, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append(value.data(using: .utf8) ?? Data())
            body.append("\r\n".data(using: .utf8)!)
        }
        if let file {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append(
                "Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.fileName)\"\r\n"
                    .data(using: .utf8)!
            )
            body.append("Content-Type: \(file.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(file.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if !isRetry {
                        _ = try await refreshTokens()
                        return try await uploadProfileForm(path: path, fields: fields, file: file, isRetry: true)
                    }
                    throw APIError.unauthorized
                }
                if !(200...299).contains(http.statusCode) {
                    if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                       !errResp.error.isEmpty {
                        throw APIError.serverError(errResp.error)
                    }
                    throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
                }
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func get(path: String, isRetry: Bool = false) async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let token = KeychainService.read(key: .accessToken)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    if !isRetry {
                        _ = try await refreshTokens()
                        return try await get(path: path, isRetry: true)
                    }
                    throw APIError.unauthorized
                }
                if !(200...299).contains(http.statusCode) {
                    if let errResp = try? JSONDecoder().decode(ErrorResponse.self, from: data),
                       !errResp.error.isEmpty {
                        throw APIError.serverError(errResp.error)
                    }
                    throw APIError.serverError("Ошибка сервера (\(http.statusCode))")
                }
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            throw APIError.networkError(error)
        }
    }
}

extension Error {
    /// Pull-to-refresh и уход со экрана отменяют `URLSession` (-999); это не сбой загрузки.
    var finside_isCancellationLike: Bool {
        if self is CancellationError { return true }
        let ns = self as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        if let api = self as? APIError, case .networkError(let inner) = api {
            return inner.finside_isCancellationLike
        }
        return false
    }
}

private extension String {
    /// Значение query-параметра (кириллица, пробелы).
    var forURLQuery: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? self
    }
}

// MARK: - Регистрация, тарифы и подписка
//
// Расширение лежит в том же файле, что и APIService, потому что сетевые
// помощники (post/get/postAuthJSONChecked) приватные и из другого файла
// недоступны.

struct SubscriptionInfo: Codable {
    let status: String
    let plan: String?
    let planId: Int?
    let isTrial: Bool
    let trialEndDate: String?
    let endDate: String?
    let daysRemaining: Int
    let needsPaywall: Bool

    enum CodingKeys: String, CodingKey {
        case status, plan
        case planId = "plan_id"
        case isTrial = "is_trial"
        case trialEndDate = "trial_end_date"
        case endDate = "end_date"
        case daysRemaining = "days_remaining"
        case needsPaywall = "needs_paywall"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "none"
        plan = try c.decodeIfPresent(String.self, forKey: .plan)
        planId = try c.decodeIfPresent(Int.self, forKey: .planId)
        isTrial = try c.decodeIfPresent(Bool.self, forKey: .isTrial) ?? false
        trialEndDate = try c.decodeIfPresent(String.self, forKey: .trialEndDate)
        endDate = try c.decodeIfPresent(String.self, forKey: .endDate)
        daysRemaining = try c.decodeIfPresent(Int.self, forKey: .daysRemaining) ?? 0
        needsPaywall = try c.decodeIfPresent(Bool.self, forKey: .needsPaywall) ?? true
    }
}

/// Подготовка рабочего пространства: схема тенанта создаётся в фоне.
struct ProvisioningState: Codable {
    /// pending | ready | failed
    let status: String
    let message: String

    var isReady: Bool { status == "ready" }
    var isFailed: Bool { status == "failed" }
}

struct RegistrationStatusResponse: Codable {
    let provisioning: ProvisioningState
    let subscription: SubscriptionInfo?
}

struct RegisterVerifyResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let user: UserInfo
    let provisioning: ProvisioningState?

    enum CodingKeys: String, CodingKey {
        case user, provisioning
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
    }
}

/// Ответ на шаг регистрации, после которого ждём код с почты.
struct RegisterOtpResponse: Codable {
    let status: String
    let email: String?
    let otpExpiresIn: Int?
    let resendAfter: Int?

    enum CodingKeys: String, CodingKey {
        case status, email
        case otpExpiresIn = "otp_expires_in"
        case resendAfter = "resend_after"
    }
}

struct PlanInfo: Codable, Identifiable {
    let id: Int
    let name: String
    let description: String
    let appleProductId: String
    let price: String
    let billingCycle: String
    let hasTrial: Bool
    let trialDays: Int

    enum CodingKeys: String, CodingKey {
        case id, name, description, price
        case appleProductId = "apple_product_id"
        case billingCycle = "billing_cycle"
        case hasTrial = "has_trial"
        case trialDays = "trial_days"
    }
}

struct PlansResponse: Codable {
    let plans: [PlanInfo]
    let appAccountToken: String?
    let subscription: SubscriptionInfo?

    enum CodingKeys: String, CodingKey {
        case plans, subscription
        case appAccountToken = "app_account_token"
    }
}

struct SubscriptionStatusResponse: Codable {
    let subscription: SubscriptionInfo
}

extension APIService {

    // MARK: Регистрация

    func register(
        brandName: String,
        email: String,
        password: String,
        passwordConfirm: String
    ) async throws -> RegisterOtpResponse {
        let body: [String: String] = [
            "brand_name": brandName.trimmingCharacters(in: .whitespacesAndNewlines),
            "email": Self.normalizedEmail(email),
            "password": password,
            "password_confirm": passwordConfirm,
            "agree": "true",
            "agree_privacy": "true",
        ]
        let data = try await post(path: "/auth/register/", body: body)
        return try JSONDecoder().decode(RegisterOtpResponse.self, from: data)
    }

    /// Подтверждает код и сразу логинит: сервер возвращает те же токены, что и вход.
    ///
    /// Отвечает быстро — рабочее пространство тенанта готовится уже в фоне,
    /// за ним следит `fetchRegistrationStatus()`.
    func verifyRegistrationOtp(email: String, code: String) async throws -> RegisterVerifyResponse {
        let body: [String: String] = [
            "email": Self.normalizedEmail(email),
            "code": code,
        ]
        let data = try await post(path: "/auth/register/verify/", body: body)
        let resp = try JSONDecoder().decode(RegisterVerifyResponse.self, from: data)
        KeychainService.save(key: .accessToken, value: resp.accessToken)
        KeychainService.save(key: .refreshToken, value: resp.refreshToken)
        NotificationCenter.default.post(name: .finsideTokensRefreshed, object: nil)
        return resp
    }

    /// Готово ли рабочее пространство после подтверждения кода.
    func fetchRegistrationStatus() async throws -> ProvisioningState {
        let data = try await get(path: "/auth/register/status/")
        return try JSONDecoder().decode(RegistrationStatusResponse.self, from: data).provisioning
    }

    func resendRegistrationOtp(email: String) async throws -> RegisterOtpResponse {
        let body: [String: String] = ["email": Self.normalizedEmail(email)]
        let data = try await post(path: "/auth/register/resend/", body: body)
        return try JSONDecoder().decode(RegisterOtpResponse.self, from: data)
    }

    // MARK: Тарифы и подписка

    func fetchPlans() async throws -> PlansResponse {
        let data = try await get(path: "/subscriptions/plans/")
        return try JSONDecoder().decode(PlansResponse.self, from: data)
    }

    func fetchSubscriptionStatus() async throws -> SubscriptionInfo {
        let data = try await get(path: "/subscriptions/status/")
        return try JSONDecoder().decode(SubscriptionStatusResponse.self, from: data).subscription
    }

    /// Сообщает серверу id транзакции. Факт покупки сервер проверяет у Apple сам.
    @discardableResult
    func verifyApplePurchase(transactionId: String) async throws -> SubscriptionInfo {
        let data = try await postAuthJSONChecked(
            path: "/subscriptions/apple/verify/",
            json: ["transaction_id": transactionId]
        )
        return try JSONDecoder().decode(SubscriptionStatusResponse.self, from: data).subscription
    }

    /// Включает подписку без оплаты. Только для отладки.
    ///
    /// На сервере закрыто настройкой ALLOW_DEV_SUBSCRIPTION_ACTIVATION, в
    /// приложении вызывается только из DEBUG-сборок. В релизе этого пути нет:
    /// обход оплаты и прямая причина отклонения в App Review.
    @discardableResult
    func devActivateSubscription() async throws -> SubscriptionInfo {
        let data = try await postAuthJSONChecked(
            path: "/subscriptions/dev-activate/",
            json: [:]
        )
        return try JSONDecoder().decode(SubscriptionStatusResponse.self, from: data).subscription
    }

    private static func normalizedEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
