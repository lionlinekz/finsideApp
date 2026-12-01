import SwiftUI

/// Настройки → Заблокированные пользователи.
struct BlockedUsersView: View {
    @Environment(ChatService.self) private var chatService
    @State private var errorMessage: String?

    var body: some View {
        List { Group {
            if chatService.blockedUsers.isEmpty {
                Text("Вы никого не заблокировали.")
                    .foregroundStyle(.secondary)
            }
            ForEach(chatService.blockedUsers) { user in
                HStack {
                    Text(user.name)
                    Spacer()
                    Button("Разблокировать") {
                        Task { errorMessage = await chatService.unblock(userId: user.id) }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
            }
        }.appListRowBackground() }.appScreenBackground().appListBackground()
        .navigationTitle("Заблокированные")
        .navigationBarTitleDisplayMode(.inline)
        .task { await chatService.loadBlockedUsers() }
        .alert(
            "Не получилось",
            isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
