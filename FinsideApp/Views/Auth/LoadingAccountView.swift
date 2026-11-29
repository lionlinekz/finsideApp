import SwiftUI

/// Профиль ещё не загружен (первый вход после обновления без сети и т.п.).
/// Пока он неизвестен, нельзя решить, показывать главную или онбординг.
struct LoadingAccountView: View {
    @Environment(AppState.self) private var appState
    @State private var failed = false

    var body: some View {
        VStack(spacing: 16) {
            if failed {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("Не удалось загрузить профиль")
                    .font(.headline)
                Text("Проверьте подключение к интернету и попробуйте ещё раз.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Повторить") { Task { await load() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 8)
                Button("Выйти") { appState.logout() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView("Загружаем профиль…")
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appPlainBackground)
        .task { await load() }
    }

    private func load() async {
        failed = false
        failed = await !appState.loadAccount()
    }
}
