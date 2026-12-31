import SwiftUI

@main
struct ShtilApp: App {
    @State private var model = ShtilApp.makeModel()
    @Environment(\.scenePhase) private var phase
    @AppStorage("tidyHours") private var tidyHours = 0

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { url in
                    // Ссылка из другого приложения не должна пропасть за замком.
                    if model.isLocked { model.leavePrivate() }
                    model.open(url)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in model.trim() }
                .overlay {
                    // В переключателе приложений приватная страница не видна.
                    if phase != .active, model.space?.isPrivate == true {
                        Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
                    }
                }
        }
        .onChange(of: phase) { _, now in
            if now == .background {
                model.leave()
                model.save()
            }
            if now == .active {
                model.tidy(hours: tidyHours)
                // Страница могла не успеть загрузиться, пока приложение засыпало.
                if let page = model.activePage, page.failure != nil { page.reload() }
            }
        }
    }

    /// Тестам нужен чистый браузер, который не ходит в интернет сам, а замок в нём не открывается.
    private static func makeModel() -> BrowserModel {
        let process = ProcessInfo.processInfo
        let testing = process.arguments.contains("-clean") || process.environment["XCTestConfigurationFilePath"] != nil
        guard testing else { return BrowserModel() }
        return BrowserModel(folder: .temporaryDirectory.appending(path: UUID().uuidString), live: false, owner: { _ in false })
    }
}
