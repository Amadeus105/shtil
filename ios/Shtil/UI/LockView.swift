import SwiftUI

/// Вместо приватных вкладок, пока владелец не подтвердит себя.
struct LockView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    /// Сами спрашиваем один раз, дальше только по кнопке: иначе после отказа запрос появлялся бы без конца.
    @State private var asked = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 46)).foregroundStyle(theme.soft).accessibilityHidden(true)
            Text("Приватные вкладки заперты").font(.system(.title2, design: .rounded, weight: .bold))
            Text("Откроются по Face ID или код-паролю.").foregroundStyle(theme.soft)
            Spacer()
            Button { Task { await model.unlock() } } label: {
                Text("Открыть").fontWeight(.semibold)
                    .foregroundStyle(theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(theme.accent, in: Capsule())
            }
            .buttonStyle(Pressed())
            Button("К обычным вкладкам") {
                model.layer = nil
                model.leavePrivate()
            }
                .fontWeight(.semibold)
                .frame(height: 48)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: ask)
        .onChange(of: phase) { _, now in
            if now == .background { asked = false }
            ask()
        }
    }

    private func ask() {
        guard phase == .active, !asked else { return }
        asked = true
        Task { await model.unlock() }
    }
}
