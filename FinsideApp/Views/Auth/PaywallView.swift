import StoreKit
import SwiftUI

/// Выбор тарифа и покупка подписки через App Store.
///
/// Цена показывается из StoreKit (`displayPrice`), а не из нашей базы: она уже
/// в валюте магазина пользователя, и показывать другую App Review не разрешает.
///
/// Пробный период — тоже только из StoreKit (`introductoryOffer`) и только если
/// Apple подтверждает, что пользователь на него имеет право. App Review
/// отклоняет экран, где упомянут триал, которого нет в App Store Connect,
/// и экран, где триал заметнее суммы списания (3.1.2(c)). Поэтому сумма
/// списания здесь — самый крупный элемент, а триал идёт под ней мелко.
struct PaywallView: View {
    @Environment(AppState.self) private var appState
    @State private var store = StoreKitService.shared

    @State private var plans: [PlanInfo] = []
    @State private var appAccountToken: UUID?
    @State private var selectedProductId: String?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isRestoring = false
    @State private var isActivatingWithoutPurchase = false
    /// Продукты, на пробный период которых у этого Apple ID есть право.
    @State private var trialEligibleProductIds: Set<String> = []

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Загружаем тарифы…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content
                }
            }
            .background(Color.appPlainBackground)
            .task {
                await load()
                if await store.confirmUnfinishedTransactions() {
                    await appState.recheckSubscription()
                }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 0) {
                header

                if plans.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 12) {
                        ForEach(plans) { plan in
                            PlanCard(
                                plan: plan,
                                product: store.product(for: plan.appleProductId),
                                showsTrial: trialEligibleProductIds.contains(plan.appleProductId),
                                isSelected: selectedProductId == plan.appleProductId
                            ) {
                                selectedProductId = plan.appleProductId
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                }

                if !plans.isEmpty {
                    SubscriptionBenefits()
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                }

                if plans.isEmpty, let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                }

                #if DEBUG
                if !hasPurchasableProduct {
                    debugActivation
                }
                #endif

                footer
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !plans.isEmpty { purchaseBar }
        }
    }

    /// Кнопка и ошибка всегда на виду: на маленьких экранах список того,
    /// что входит в подписку, уводит их за край.
    private var purchaseBar: some View {
        VStack(spacing: 10) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            if hasPurchasableProduct {
                purchaseButton
            } else {
                Text("App Store не отдал подписку. Проверьте интернет и обновите.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Обновить") { Task { await load() } }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var header: some View {
        VStack(spacing: 8) {
            Text("Подписка Finside")
                .font(.title.bold())

            Text("Доступ ко всем функциям приложения для вашей компании и сотрудников")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .padding(.top, 40)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("Тарифы пока недоступны")
                .font(.headline)
            Text("Попробуйте позже или напишите в поддержку.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Обновить") {
                Task { await load() }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 32)
        .padding(.top, 40)
    }

    /// Купить нечего: либо сервер не отдал тарифов, либо StoreKit не нашёл
    /// продукты (подписка ещё не заведена в App Store Connect).
    private var hasPurchasableProduct: Bool {
        plans.contains { store.product(for: $0.appleProductId) != nil }
    }

    #if DEBUG
    /// Обход оплаты для отладки. Только в DEBUG-сборках и только если сервер
    /// это разрешил (ALLOW_DEV_SUBSCRIPTION_ACTIVATION). В релиз не попадает.
    ///
    /// Показывается, когда купить нечего — иначе на проде, где у тарифа
    /// заполнен apple_product_id, а продукта в App Store Connect ещё нет,
    /// экран оказывался тупиком: карточка «недоступен» и серая кнопка.
    @ViewBuilder
    private var debugActivation: some View {
        VStack(spacing: 8) {
            Divider()
                .padding(.vertical, 16)

            if !plans.isEmpty {
                Text("Продукты не пришли из App Store — подписка ещё не заведена в App Store Connect.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 4)
            }

            Button {
                Task { await activateWithoutPurchase() }
            } label: {
                if isActivatingWithoutPurchase {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 22)
                } else {
                    Text("Продолжить без тарифа")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 22)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isActivatingWithoutPurchase)

            Text("Отладочный режим, в релизе кнопки нет")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 32)
    }
    #endif

    private var purchaseButton: some View {
        Button {
            Task { await purchase() }
        } label: {
            if store.isPurchasing {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 22)
            } else {
                Text("Оформить подписку")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 22)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(selectedProduct == nil || store.isPurchasing)
    }

    /// Право на пробный период решает Apple: оффер должен быть заведён в
    /// App Store Connect, а Apple ID — ещё им не пользоваться.
    private func loadTrialEligibility() async {
        var eligible: Set<String> = []
        for plan in plans {
            guard let product = store.product(for: plan.appleProductId),
                  let subscription = product.subscription,
                  subscription.introductoryOffer?.paymentMode == .freeTrial,
                  await subscription.isEligibleForIntroOffer
            else { continue }
            eligible.insert(plan.appleProductId)
        }
        trialEligibleProductIds = eligible
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Button {
                Task { await restore() }
            } label: {
                if isRestoring {
                    ProgressView()
                } else {
                    Text("Восстановить покупки")
                }
            }
            .font(.subheadline)
            .disabled(isRestoring)

            Text("Для работы в приложении нужна подписка. Оплата списывается с Apple ID при подтверждении покупки. Подписка продлевается автоматически, пока её не отменить в настройках Apple ID — не позднее чем за 24 часа до конца текущего периода.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            HStack(spacing: 16) {
                Link("Условия использования", destination: AuthLinks.terms)
                Link("Политика конфиденциальности", destination: AuthLinks.privacy)
            }
            .font(.caption2)

            HStack(spacing: 20) {
                Button("Выйти") {
                    appState.logout()
                }
                .foregroundStyle(.secondary)

                // Удаление доступно и без подписки (App Store 5.1.1(v)).
                NavigationLink("Удалить аккаунт") {
                    DeleteAccountView()
                }
                .foregroundStyle(.red)
            }
            .font(.caption)
        }
        .padding(.top, 24)
        .padding(.bottom, 36)
    }

    private var selectedProduct: Product? {
        guard let selectedProductId else { return nil }
        return store.product(for: selectedProductId)
    }

    // MARK: - Действия

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let response = try await APIService.shared.fetchPlans()
            plans = response.plans
            appAccountToken = response.appAccountToken.flatMap(UUID.init(uuidString:))
            try await store.loadProducts(ids: plans.map(\.appleProductId))
            await loadTrialEligibility()
            // Продукт мог не приехать из App Store — выбираем первый доступный.
            selectedProductId = plans.first { store.product(for: $0.appleProductId) != nil }?
                .appleProductId
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func purchase() async {
        guard let product = selectedProduct else { return }
        errorMessage = nil
        do {
            switch try await store.purchase(product, appAccountToken: appAccountToken) {
            case .success:
                appState.subscriptionActivated()
            case .cancelled:
                break
            case .pending:
                errorMessage = "Покупка ожидает подтверждения. Мы откроем доступ, как только Apple её подтвердит."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    #if DEBUG
    /// Включить подписку без оплаты. Сервер откажет, если это не разрешено.
    private func activateWithoutPurchase() async {
        isActivatingWithoutPurchase = true
        errorMessage = nil
        defer { isActivatingWithoutPurchase = false }
        do {
            try await APIService.shared.devActivateSubscription()
            appState.subscriptionActivated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    #endif

    private func restore() async {
        isRestoring = true
        errorMessage = nil
        defer { isRestoring = false }
        do {
            if try await store.restorePurchases() {
                appState.subscriptionActivated()
            } else {
                errorMessage = "Активных покупок на этом Apple ID не найдено."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Что человек получает за цену подписки (App Store 3.1.2(c)).
/// Только то, что действительно есть в приложении.
struct SubscriptionBenefits: View {
    private static let items: [(icon: String, title: String, detail: String)] = [
        ("doc.text", "Загрузка банковских выписок", "Операции из выписки попадают в учёт"),
        ("wand.and.stars", "Категории и правила", "Доходы и расходы раскладываются по вашим правилам"),
        ("chart.pie", "Финансы на одном экране", "Поступления, расходы и остатки по счетам"),
        ("checkmark.seal", "Согласование платежей", "Запросы, решения и квитанции в чате с командой"),
        ("calendar", "Платёжный календарь", "Плановые платежи и отметка об оплате"),
        ("person.2", "Команда и филиалы", "Сотрудники с ролями, филиалы и банковские счета"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Что входит в подписку")
                .font(.headline)
            ForEach(Self.items, id: \.title) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.icon)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlanCard: View {
    let plan: PlanInfo
    let product: Product?
    /// Показывать пробный период: он заведён в App Store Connect и Apple ID имеет на него право.
    let showsTrial: Bool
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    if let product {
                        // Сумма списания — главный элемент экрана (App Store 3.1.2(c)).
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(product.displayPrice)
                                .font(.title.bold())
                                .foregroundStyle(.primary)
                            Text(periodTitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if let trialText {
                            Text(trialText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("недоступен")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .background(.appSurface, in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .disabled(product == nil)
        .opacity(product == nil ? 0.5 : 1)
    }

    /// Название и описание — из App Store Connect, чтобы совпадать с окном
    /// оплаты Apple. Серверные plan.name/description — запасной вариант, пока
    /// продукт не загрузился: в них тексты веб-тарифов, не про iOS.
    private var title: String {
        if let name = product?.displayName, !name.isEmpty { return name }
        return plan.name
    }

    private var subtitle: String {
        if let product { return product.description }
        return ""
    }

    /// Срок подписки — тоже из App Store, а не из нашей базы.
    private var periodTitle: String {
        if let period = product?.subscription?.subscriptionPeriod {
            switch (period.unit, period.value) {
            case (.month, 1): return "в месяц"
            case (.month, 3): return "в квартал"
            case (.month, 6): return "за 6 месяцев"
            case (.year, 1): return "в год"
            case (.week, 1): return "в неделю"
            case (.day, let n): return "за \(n) \(dayWord(n))"
            default: break
            }
        }
        switch plan.billingCycle {
        case "monthly": return "в месяц"
        case "quarterly": return "в квартал"
        case "yearly": return "в год"
        default: return ""
        }
    }

    /// «Первые 3 дня бесплатно, затем 9 990 ₸ в месяц» — длительность триала
    /// и сумма после него, как требует App Review.
    private var trialText: String? {
        guard showsTrial,
              let product,
              let offer = product.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial
        else { return nil }
        let length = trialLength(offer.period)
        return "Первые \(length) бесплатно, затем \(product.displayPrice) \(periodTitle)"
    }

    private func trialLength(_ period: Product.SubscriptionPeriod) -> String {
        let n = period.value
        switch period.unit {
        case .day: return "\(n) \(dayWord(n))"
        case .week: return n == 1 ? "7 дней" : "\(n * 7) \(dayWord(n * 7))"
        case .month: return n == 1 ? "месяц" : "\(n) мес."
        case .year: return n == 1 ? "год" : "\(n) г."
        @unknown default: return "\(n) \(dayWord(n))"
        }
    }

    private func dayWord(_ n: Int) -> String {
        if 11...14 ~= n % 100 { return "дней" }
        switch n % 10 {
        case 1: return "день"
        case 2, 3, 4: return "дня"
        default: return "дней"
        }
    }
}

#Preview {
    PaywallView()
        .environment(AppState())
}
