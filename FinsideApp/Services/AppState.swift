import SwiftUI
import CryptoKit

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    /// `nil` = следовать системной теме
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AuthScreen: Equatable {
    case login
    case signUp
    /// Ввод кода с почты. Email носим с собой: экран может пережить перезапуск флоу.
    case otp(email: String)
    /// Выбор тарифа. Показывается только владельцу без действующей подписки.
    case paywall
    case pinSetup
    case lockScreen
    /// Обязательные задачи после оплаты. Пока не все выполнены, именно этот
    /// экран показывается вместо главной — см. `AppState.onboardingTasksCompleted`.
    case onboardingTasks
    /// Профиль ещё не загружен: неизвестно, открывать главную или онбординг.
    case loadingAccount
    case main
}

@MainActor
@Observable
final class AppState {
    private static let appearanceStorageKey = "finside.appearance"
    /// Заметки прежних версий — без привязки к аккаунту.
    private static let legacyTasksStorageKey = "finside.task_items.v1"

    private static func tasksStorageKey(userId: Int) -> String {
        "finside.task_items.v2.\(userId)"
    }

    var currentScreen: AuthScreen = .login
    /// Deep link из Share Extension, если приложение ещё на экране PIN / логина.
    var pendingChatOpenConversationId: Int?
    var user: UserInfo? {
        didSet {
            cacheUser()
            loadTasksForCurrentUser()
        }
    }
    var isLoading = false
    var errorMessage: String?

    /// Локальные задачи (как во Finpro), сохраняются на устройстве.
    var taskItems: [TaskItem] = []

    /// Выполненные задачи онбординга хранятся на сервере (`user`), привязаны
    /// к аккаунту — не к устройству. Пока `user` не загружен, показываем
    /// `.loadingAccount`, а не онбординг.
    var onboardingTasksCompleted: Bool {
        guard let done = user?.onboardingCompletedTasks else { return false }
        return OnboardingTask.all.allSatisfy { done.contains($0.id) }
    }

    var appearancePreference: AppearancePreference {
        didSet {
            UserDefaults.standard.set(appearancePreference.rawValue, forKey: Self.appearanceStorageKey)
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.appearanceStorageKey)
        self.appearancePreference = saved.flatMap { AppearancePreference(rawValue: $0) } ?? .system
        if KeychainService.hasTokens,
           let cached = KeychainService.read(key: .cachedUser),
           let cachedUser = try? JSONDecoder().decode(UserInfo.self, from: Data(cached.utf8)) {
            user = cachedUser
        }
        loadTasksForCurrentUser()
        determineInitialScreen()
    }

    func determineInitialScreen() {
        if KeychainService.hasTokens {
            if KeychainService.hasPin {
                // PIN уже стоит — значит, подписку проверили при предыдущем
                // входе. `unlockToMain()` перепроверит её снова после ввода PIN.
                currentScreen = .lockScreen
            } else {
                // PIN не задан — прошлый запуск прервался до онбординга,
                // возможно прямо на пайволле. Показываем pinSetup сразу, но
                // сверяем подписку и возвращаем на пайволл, если она не оплачена.
                currentScreen = .pinSetup
                Task {
                    await refreshAuthenticatedUser()
                    if user?.needsPaywall == true { currentScreen = .paywall }
                }
            }
        } else {
            currentScreen = .login
        }
    }

    // MARK: - Login

    func login(email: String, password: String) async {
        isLoading = true
        errorMessage = nil
        do {
            let response = try await APIService.shared.login(email: email, password: password)
            user = response.user
            routeAfterAuth()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    /// Куда вести после успешной авторизации.
    ///
    /// Неоплаченная подписка перевешивает всё остальное: без неё в приложении
    /// нечего показывать. Сотрудника экран тарифов не касается — см.
    /// `UserInfo.needsPaywall`.
    func routeAfterAuth() {
        if user?.needsPaywall == true {
            currentScreen = .paywall
        } else if KeychainService.hasPin {
            routeToMainOrOnboarding()
        } else {
            currentScreen = .pinSetup
        }
    }

    // MARK: - Регистрация

    func startSignUp() {
        errorMessage = nil
        currentScreen = .signUp
    }

    func backToLogin() {
        errorMessage = nil
        currentScreen = .login
    }

    /// Создаёт аккаунт и отправляет код на почту. `true` — можно идти на экран кода.
    func signUp(
        brandName: String,
        email: String,
        password: String,
        passwordConfirm: String
    ) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            _ = try await APIService.shared.register(
                brandName: brandName,
                email: email,
                password: password,
                passwordConfirm: passwordConfirm
            )
            currentScreen = .otp(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Подтверждает код. Сервер в ответ выдаёт токены — отдельный вход не нужен.
    ///
    /// Никуда не переводит: экран кода сам показывает галочку, а затем ждёт
    /// готовности рабочего пространства через `awaitWorkspaceReady()`.
    /// Возвращает true, если код принят.
    func verifyOtp(email: String, code: String) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let response = try await APIService.shared.verifyRegistrationOtp(email: email, code: code)
            user = response.user
            MetaAnalytics.logCompletedRegistration()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Ждёт, пока сервер создаст схему тенанта. Возвращает текст ошибки либо nil.
    ///
    /// Создание занимает несколько секунд, поэтому идёт в фоне на сервере —
    /// подтверждение кода на нём не задерживается.
    func awaitWorkspaceReady(
        onStatus: @escaping (String) -> Void
    ) async -> String? {
        let deadline = Date().addingTimeInterval(120)

        while Date() < deadline {
            do {
                let state = try await APIService.shared.fetchRegistrationStatus()
                onStatus(state.message)
                if state.isReady {
                    // Подписка могла появиться за это время — перечитываем.
                    await refreshAuthenticatedUser()
                    return nil
                }
                if state.isFailed {
                    return state.message
                }
            } catch {
                // Сеть моргнула — не сдаёмся, пробуем до конца срока.
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return "Не дождались готовности рабочего пространства. Попробуйте войти позже."
    }

    /// Повторная отправка кода. Возвращает текст ошибки либо nil.
    func resendOtp(email: String) async -> String? {
        do {
            _ = try await APIService.shared.resendRegistrationOtp(email: email)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Подписка

    /// Подписка оплачена — ведём дальше на PIN/онбординг, без промежуточного
    /// приветственного экрана: он противоречил следующим обязательным шагам.
    func subscriptionActivated() {
        errorMessage = nil
        if KeychainService.hasPin {
            routeToMainOrOnboarding()
        } else {
            currentScreen = .pinSetup
        }
        Task { await refreshAuthenticatedUser() }
    }

    // MARK: - PIN

    func setPin(_ pin: String) {
        let hash = SHA256.hash(data: Data(pin.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        KeychainService.save(key: .pinHash, value: hash)
        KeychainService.delete(key: .pinFailedAttempts)
        routeToMainOrOnboarding()
    }

    func verifyPin(_ pin: String) -> Bool {
        guard let stored = KeychainService.read(key: .pinHash) else { return false }
        let hash = SHA256.hash(data: Data(pin.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return hash == stored
    }

    /// Сколько раз подряд можно ошибиться с PIN, прежде чем разлогинить.
    /// PIN всего из 4 цифр — без лимита он подбирается перебором.
    static let maxPinAttempts = 10

    /// Возвращает true, если PIN верный и приложение разблокировано.
    @discardableResult
    func unlockWithPin(_ pin: String) -> Bool {
        if verifyPin(pin) {
            KeychainService.delete(key: .pinFailedAttempts)
            errorMessage = nil
            unlockToMain()
            return true
        }

        // Счётчик в Keychain, чтобы перезапуск приложения его не сбрасывал.
        let failed = (KeychainService.read(key: .pinFailedAttempts).flatMap(Int.init) ?? 0) + 1
        if failed >= Self.maxPinAttempts {
            logout()
            errorMessage = "Слишком много неверных попыток PIN. Войдите заново"
            return false
        }
        KeychainService.save(key: .pinFailedAttempts, value: String(failed))
        let left = Self.maxPinAttempts - failed
        errorMessage = left <= 3 ? "Неверный PIN. Осталось попыток: \(left)" : "Неверный PIN"
        return false
    }

    // MARK: - Biometric

    func unlockWithBiometrics() async {
        let success = await BiometricService.authenticate()
        if success {
            KeychainService.delete(key: .pinFailedAttempts)
            errorMessage = nil
            unlockToMain()
        }
    }

    /// Общий выход с экрана блокировки: сразу на главный, затем сверка подписки.
    private func unlockToMain() {
        routeToMainOrOnboarding()
        // `.loadingAccount` загружает профиль сам.
        guard currentScreen != .loadingAccount else { return }
        Task { await refreshAndReroute() }
    }

    /// Главная доступна только после обязательных задач онбординга.
    private func routeToMainOrOnboarding() {
        guard user != nil else {
            currentScreen = .loadingAccount
            return
        }
        currentScreen = onboardingTasksCompleted ? .main : .onboardingTasks
    }

    /// Загрузить профиль на экране ожидания. `false` — не вышло, можно повторить.
    func loadAccount() async -> Bool {
        await refreshAuthenticatedUser()
        guard currentScreen == .loadingAccount else { return true }
        guard let user else { return false }
        if user.needsPaywall {
            currentScreen = .paywall
        } else {
            routeToMainOrOnboarding()
        }
        return true
    }

    /// Сверка с сервером: подписка могла закончиться, онбординг — завершиться на другом устройстве.
    func refreshAndReroute() async {
        await refreshAuthenticatedUser()
        guard currentScreen == .main || currentScreen == .onboardingTasks else { return }
        if user?.needsPaywall == true {
            currentScreen = .paywall
        } else if currentScreen == .onboardingTasks, onboardingTasksCompleted {
            currentScreen = .main
        }
    }

    /// Подписку могли подтвердить, пока открыт экран оплаты.
    func recheckSubscription() async {
        guard currentScreen == .paywall else { return }
        await refreshAuthenticatedUser()
        guard currentScreen == .paywall, let user, !user.needsPaywall else { return }
        errorMessage = nil
        if KeychainService.hasPin {
            routeToMainOrOnboarding()
        } else {
            currentScreen = .pinSetup
        }
    }

    // MARK: - Блокировка при сворачивании

    /// Сколько приложение может пробыть в фоне без повторного ввода PIN.
    private static let backgroundLockGrace: TimeInterval = 30
    private var enteredBackgroundAt: Date?

    func appDidEnterBackground() {
        enteredBackgroundAt = Date()
    }

    /// Вызывается при возврате в приложение: если в фоне провели дольше
    /// `backgroundLockGrace`, снова показываем экран PIN.
    func appDidBecomeActive() {
        guard let since = enteredBackgroundAt else { return }
        enteredBackgroundAt = nil
        guard Date().timeIntervalSince(since) >= Self.backgroundLockGrace,
              currentScreen == .main || currentScreen == .onboardingTasks,
              KeychainService.hasTokens,
              KeychainService.hasPin
        else { return }
        errorMessage = nil
        currentScreen = .lockScreen
    }

    /// Обновляет `user` с сервера (аватар и т.д.), если есть сохранённые токены.
    func refreshAuthenticatedUser() async {
        guard KeychainService.hasTokens else { return }
        do {
            let fresh = try await APIService.shared.me()
            // Пока шёл запрос, пользователь мог выйти.
            guard KeychainService.hasTokens else { return }
            user = fresh
        } catch {
            // истёк токен — остаёмся без обновления; сеть восстановится при следующем запросе
        }
    }

    // MARK: - Онбординг

    /// Отмечает задачу выполненной на сервере (привязано к аккаунту) и, если
    /// это была последняя, открывает главную. Не вышло — показываем ошибку в чек-листе.
    func completeOnboardingTask(_ id: String) {
        Task {
            errorMessage = nil
            do {
                user = try await APIService.shared.completeOnboardingTask(id: id)
            } catch {
                if currentScreen == .onboardingTasks {
                    errorMessage = "Не удалось отметить задачу: \(error.localizedDescription)"
                }
                return
            }
            if currentScreen == .onboardingTasks, onboardingTasksCompleted {
                currentScreen = .main
            }
        }
    }

    // MARK: - Logout

    func logout() {
        if let accessToken = KeychainService.read(key: .accessToken) {
            PushRegistrationService.shared.unregister(accessToken: accessToken)
        }
        clearLocalSession()
        errorMessage = nil
    }

    /// Refresh-токен больше не действует — на экран входа.
    func handleSessionExpired() {
        guard currentScreen != .login, KeychainService.hasTokens else { return }
        clearLocalSession()
        errorMessage = "Сессия истекла. Войдите снова"
    }

    /// Удаляет аккаунт на сервере и выходит. Push-токен сервер удаляет сам вместе с пользователем.
    func deleteAccount() async throws {
        try await APIService.shared.deleteAccount()
        if let id = user?.id {
            UserDefaults.standard.removeObject(forKey: Self.tasksStorageKey(userId: id))
        }
        clearLocalSession()
    }

    private func clearLocalSession() {
        // Заметки остаются в хранилище аккаунта и вернутся при следующем входе.
        user = nil
        KeychainService.clearAll()
        pendingChatOpenConversationId = nil
        currentScreen = .login
    }

    // MARK: - Tasks (локально)

    func addUserTask(title: String, deadline: Date?, priority: TaskPriority) {
        let item = TaskItem(
            title: title,
            deadline: deadline,
            createdAt: Date(),
            priority: priority,
            isDone: false,
            origin: .user
        )
        taskItems.insert(item, at: 0)
        persistTasks()
    }

    func toggleTaskDone(id: UUID) {
        guard let i = taskItems.firstIndex(where: { $0.id == id }) else { return }
        taskItems[i].isDone.toggle()
        persistTasks()
    }

    func removeTask(id: UUID) {
        taskItems.removeAll { $0.id == id }
        persistTasks()
    }

    private func cacheUser() {
        guard let user,
              let data = try? JSONEncoder().encode(user),
              let json = String(data: data, encoding: .utf8)
        else { return }
        KeychainService.save(key: .cachedUser, value: json)
    }

    private var tasksOwnerId: Int?

    private func loadTasksForCurrentUser() {
        guard let id = user?.id else {
            tasksOwnerId = nil
            taskItems = []
            return
        }
        guard id != tasksOwnerId else { return }
        tasksOwnerId = id
        let defaults = UserDefaults.standard
        let key = Self.tasksStorageKey(userId: id)
        if let legacy = defaults.data(forKey: Self.legacyTasksStorageKey) {
            if defaults.data(forKey: key) == nil { defaults.set(legacy, forKey: key) }
            defaults.removeObject(forKey: Self.legacyTasksStorageKey)
        }
        taskItems = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([TaskItem].self, from: $0) } ?? []
    }

    private func persistTasks() {
        guard let id = tasksOwnerId, let data = try? JSONEncoder().encode(taskItems) else { return }
        UserDefaults.standard.set(data, forKey: Self.tasksStorageKey(userId: id))
    }
}
