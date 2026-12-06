import UIKit
import FacebookCore

/// Meta (Facebook) SDK для рекламы с целью «Продвижение приложения».
///
/// Установки и запуски SDK отправляет сам (`FacebookAutoLogAppEventsEnabled`),
/// регистрацию отмечаем вручную. Пока в build settings не заданы
/// `FACEBOOK_APP_ID` и `FACEBOOK_CLIENT_TOKEN`, всё здесь — no-op.
enum MetaAnalytics {

    static let isConfigured: Bool = {
        let id = Bundle.main.object(forInfoDictionaryKey: "FacebookAppID") as? String ?? ""
        let token = Bundle.main.object(forInfoDictionaryKey: "FacebookClientToken") as? String ?? ""
        return !id.isEmpty && !token.isEmpty
    }()

    static func start(
        _ application: UIApplication,
        launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) {
        guard isConfigured else { return }
        ApplicationDelegate.shared.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    static func handleOpen(_ url: URL) {
        guard isConfigured else { return }
        ApplicationDelegate.shared.application(UIApplication.shared, open: url, options: [:])
    }

    /// Пользователь подтвердил почту — аккаунт создан.
    static func logCompletedRegistration() {
        guard isConfigured else { return }
        AppEvents.shared.logEvent(
            .completedRegistration,
            parameters: [.registrationMethod: "email"]
        )
    }
}
