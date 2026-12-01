import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    private var canManageBusiness: Bool {
        appState.user?.canManageBusinessSettings ?? true
    }

    var body: some View {
        @Bindable var appState = appState
        NavigationStack {
            List { Group {
                Section {
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Уведомления", systemImage: "bell")
                    }
                    .foregroundStyle(.primary)
                }

                Section("Внешний вид") {
                    Picker(selection: $appState.appearancePreference) {
                        ForEach(AppearancePreference.allCases) { pref in
                            Text(pref.title).tag(pref)
                        }
                    } label: {
                        Label("Тема оформления", systemImage: "circle.lefthalf.filled")
                    }
                }

                Section {
                    Link(destination: AuthLinks.privacy) {
                        Label("Конфиденциальность", systemImage: "lock")
                    }
                    .foregroundStyle(.primary)
                    NavigationLink {
                        BlockedUsersView()
                    } label: {
                        Label("Заблокированные", systemImage: "person.crop.circle.badge.xmark")
                    }
                }

                if canManageBusiness {
                    Section("Бизнес") {
                        NavigationLink {
                            TeamUsersView()
                        } label: {
                            Label("Пользователи", systemImage: "person.3")
                        }
                        NavigationLink {
                            CompanySettingsView()
                        } label: {
                            Label("Компания", systemImage: "building.2.crop.circle")
                        }
                        NavigationLink {
                            BranchesView()
                        } label: {
                            Label("Филиалы", systemImage: "mappin.and.ellipse")
                        }
                        NavigationLink {
                            BankAccountsView()
                        } label: {
                            Label("Банковские счета", systemImage: "building.columns")
                        }
                        NavigationLink {
                            CategoriesView()
                        } label: {
                            Label("Категории", systemImage: "folder")
                        }
                        NavigationLink {
                            CategoryAutomationRulesView()
                        } label: {
                            Label("Правила категорий", systemImage: "wand.and.stars")
                        }
                    }
                }

                Section {
                    NavigationLink {
                        HelpSupportView()
                    } label: {
                        Label("Помощь и поддержка", systemImage: "questionmark.circle")
                    }
                    NavigationLink {
                        AboutAppView()
                    } label: {
                        Label("О приложении", systemImage: "info.circle")
                    }
                }

                Section {
                    NavigationLink {
                        AccountSettingsView()
                    } label: {
                        Label("Аккаунт", systemImage: "person.crop.circle")
                    }
                }
            }.appListRowBackground() }.appListBackground()
            .navigationTitle("Настройки")
            .toolbar {
                #if os(iOS) || os(visionOS)
                ToolbarItem(placement: .topBarTrailing) {
                    AvatarMenuButton().appToolbarPill(circle: true)
                }
                .appHideSharedBackground()
                #else
                ToolbarItem(placement: .automatic) {
                    AvatarMenuButton()
                }
                #endif
            }
        }
    }
}

private struct AboutAppView: View {
    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "—"
    }

    var body: some View {
        List { Group {
            Section {
                LabeledContent("Приложение", value: "Finside")
                LabeledContent(
                    "Версия",
                    value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))"
                )
            }
            Section {
                Link("Условия использования", destination: AuthLinks.terms)
                Link("Политика конфиденциальности", destination: AuthLinks.privacy)
                Link("Telegram-канал", destination: AuthLinks.telegram)
            }
        }.appListRowBackground() }.appScreenBackground().appListBackground()
        .navigationTitle("О приложении")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    SettingsView()
        .environment(AppState())
}
