import Foundation
import os
import StoreKit
import UIKit

/// Покупка подписки через App Store (StoreKit 2).
///
/// Приложение само никогда не решает, что подписка активна: после удачной
/// покупки оно отдаёт серверу только `transactionId`, а тот проверяет покупку
/// у Apple. Транзакция завершается (`finish()`) лишь после ответа сервера —
/// иначе при обрыве связи оплата потерялась бы.
@MainActor
@Observable
final class StoreKitService {
    static let shared = StoreKitService()

    private(set) var products: [Product] = []
    private(set) var isPurchasing = false

    private var updatesTask: Task<Void, Never>?
    private nonisolated static let log = Logger(subsystem: "kz.finside.app", category: "StoreKit")

    private init() {}

    // MARK: - Продукты

    func loadProducts(ids: [String]) async throws {
        guard !ids.isEmpty else {
            products = []
            return
        }
        let loaded = try await Product.products(for: ids)
        // Порядок от StoreKit не гарантирован — держим тот, что задал сервер.
        products = ids.compactMap { id in loaded.first { $0.id == id } }
    }

    func product(for id: String) -> Product? {
        products.first { $0.id == id }
    }

    // MARK: - Покупка

    enum PurchaseOutcome {
        case success
        case cancelled
        /// «Попросить разрешения» у родителя или ожидание подтверждения оплаты.
        case pending
    }

    func purchase(_ product: Product, appAccountToken: UUID?) async throws -> PurchaseOutcome {
        isPurchasing = true
        defer { isPurchasing = false }

        var options: Set<Product.PurchaseOption> = []
        if let appAccountToken {
            // Единственное, что связывает покупку с пользователем в вебхуке Apple:
            // уведомление приходит без авторизации.
            options.insert(.appAccountToken(appAccountToken))
        }

        // Пока у продукта есть незавершённая транзакция, StoreKit возвращает её
        // вместо новой покупки и не показывает окно оплаты.
        await finishExpiredTransactions()

        var result: Product.PurchaseResult
        do {
            result = try await startPurchase(product, options: options)
        } catch {
            // Этот Apple ID уже подписан: повторно App Store не продаёт, но
            // действующую подписку сервер может подтвердить.
            if let current = await activeEntitlement(for: product.id),
               try await confirmPaid(current) {
                return .success
            }
            throw error
        }
        if case .success(let verification) = result {
            let stale = try Self.checkVerified(verification)
            if Self.isExpired(stale) {
                await stale.finish()
                result = try await startPurchase(product, options: options)
            }
        }

        switch result {
        case .success(let verification):
            let transaction = try Self.checkVerified(verification)
            guard !Self.isExpired(transaction) else {
                await transaction.finish()
                throw APIError.serverError("App Store вернул закончившуюся подписку. Попробуйте оформить ещё раз.")
            }
            guard try await confirmPaid(transaction) else {
                throw APIError.serverError("Покупка найдена, но подписка не активна. Попробуйте ещё раз или напишите в поддержку.")
            }
            return .success
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .pending
        }
    }

    private func startPurchase(
        _ product: Product,
        options: Set<Product.PurchaseOption>
    ) async throws -> Product.PurchaseResult {
        do {
            // Окно оплаты привязываем к активной сцене: на iPad приложение
            // работает в режиме совместимости, сцен может быть несколько.
            let scene = UIApplication.shared.connectedScenes
                .first { $0.activationState == .foregroundActive }
            if let scene {
                return try await product.purchase(confirmIn: scene, options: options)
            }
            return try await product.purchase(options: options)
        } catch StoreKitError.userCancelled {
            return .userCancelled
        } catch {
            Self.log.error("purchase failed: \(String(reflecting: error), privacy: .public)")
            throw APIError.serverError(Self.purchaseMessage(error))
        }
    }

    /// Деньги уже списаны: короткий обрыв связи не должен выглядеть как ошибка покупки.
    private func confirmPaid(_ transaction: Transaction) async throws -> Bool {
        for delay in [1, 3] {
            do {
                return try await confirmWithServer(transaction)
            } catch APIError.networkError(let error) {
                Self.log.error("confirm retry: \(String(reflecting: error), privacy: .public)")
                try await Task.sleep(for: .seconds(delay))
            }
        }
        do {
            return try await confirmWithServer(transaction)
        } catch APIError.networkError {
            throw APIError.serverError("Оплата прошла, но нет связи с сервером. Проверьте интернет и нажмите «Восстановить покупки» — платить повторно не нужно.")
        }
    }

    private nonisolated static func purchaseMessage(_ error: Error) -> String {
        if let error = error as? StoreKitError {
            switch error {
            case .networkError:
                return "Нет связи с App Store. Проверьте интернет и попробуйте ещё раз."
            case .notAvailableInStorefront:
                return "Подписка недоступна в вашем регионе App Store."
            default:
                break
            }
        }
        if let error = error as? Product.PurchaseError {
            switch error {
            case .purchaseNotAllowed:
                return "Покупки запрещены в настройках устройства (Экранное время)."
            case .productUnavailable:
                return "Подписка сейчас недоступна в App Store. Попробуйте позже."
            default:
                break
            }
        }
        return "App Store не смог оформить покупку. Попробуйте ещё раз через минуту. Если оплата прошла, нажмите «Восстановить покупки»."
    }

    /// Восстановление покупок. Нужно для App Review и для переустановки приложения.
    func restorePurchases() async throws -> Bool {
        try? await AppStore.sync()

        var restored = false
        for await entitlement in Transaction.currentEntitlements {
            guard let transaction = try? Self.checkVerified(entitlement) else { continue }
            if try await confirmWithServer(transaction) { restored = true }
        }
        return restored
    }

    // MARK: - Обновления транзакций

    /// Продления, возвраты и покупки, завершённые вне приложения.
    ///
    /// Запускать при старте приложения. Без этого покупка, подтверждённая
    /// уже после закрытия экрана оплаты, до сервера не дойдёт.
    func startListeningForTransactions() {
        guard updatesTask == nil else { return }
        updatesTask = Task.detached(priority: .background) {
            for await update in Transaction.updates {
                guard let transaction = try? Self.checkVerified(update) else { continue }
                // Истёкшая или возвращённая доступа не даёт, но сервер должен о ней узнать.
                _ = try? await StoreKitService.shared.confirmWithServer(transaction)
                await MainActor.run {
                    NotificationCenter.default.post(name: .finsideSubscriptionChanged, object: nil)
                }
            }
        }
    }

    /// Оплаченные, но не подтверждённые сервером покупки: связь могла оборваться
    /// или оплата прошла до входа в аккаунт. `true` — что-то подтвердили.
    func confirmUnfinishedTransactions() async -> Bool {
        var confirmed = false
        for await pending in Transaction.unfinished {
            guard let transaction = try? Self.checkVerified(pending) else { continue }
            if Self.isExpired(transaction) {
                await transaction.finish()
            } else if (try? await confirmWithServer(transaction)) == true {
                confirmed = true
            }
        }
        return confirmed
    }

    func stopListeningForTransactions() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    // MARK: - Внутреннее

    /// `true` — сервер подтвердил, что подписка сейчас действует.
    private func confirmWithServer(_ transaction: Transaction) async throws -> Bool {
        let subscription = try await APIService.shared.verifyApplePurchase(
            transactionId: String(transaction.id)
        )
        // Только теперь Apple может считать транзакцию обработанной.
        await transaction.finish()
        return !subscription.needsPaywall
    }

    /// Закончившиеся покупки доступа не дают — держать их незавершёнными незачем.
    private func finishExpiredTransactions() async {
        for await pending in Transaction.unfinished {
            guard let transaction = try? Self.checkVerified(pending),
                  Self.isExpired(transaction) else { continue }
            await transaction.finish()
        }
    }

    private func activeEntitlement(for productId: String) async -> Transaction? {
        for await entitlement in Transaction.currentEntitlements {
            guard let transaction = try? Self.checkVerified(entitlement),
                  transaction.productID == productId,
                  !Self.isExpired(transaction) else { continue }
            return transaction
        }
        return nil
    }

    private nonisolated static func isExpired(_ transaction: Transaction) -> Bool {
        if transaction.revocationDate != nil { return true }
        guard let expires = transaction.expirationDate else { return false }
        return expires <= Date()
    }

    private nonisolated static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe):
            return safe
        case .unverified:
            throw APIError.serverError("Не удалось проверить покупку в App Store")
        }
    }
}
