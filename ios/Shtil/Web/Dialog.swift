import UIKit

/// Системные окна для вопросов со страниц.
@MainActor
enum Dialog {
    /// Как закрыть каждое открытое окно с ответом «Отмена».
    private static var shown: [UUID: () -> Void] = [:]

    private static var top: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var controller = scene?.keyWindow?.rootViewController
        while let next = controller?.presentedViewController, !next.isBeingDismissed { controller = next }
        return controller
    }

    static func dismissAll() {
        for close in Array(shown.values) { close() }
    }

    /// `mute`: добавить кнопку, которая избавляет от навязчивых окон.
    static func tell(_ title: String, _ message: String, mute: (() -> Void)? = nil) async {
        await show(title, message, mute: mute, cancelled: ()) { alert, finish in
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in finish(()) })
        }
    }

    static func confirm(_ title: String, _ message: String, yes: String, mute: (() -> Void)? = nil) async -> Bool {
        await show(title, message, mute: mute, cancelled: false) { alert, finish in
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in finish(false) })
            alert.addAction(UIAlertAction(title: yes, style: .default) { _ in finish(true) })
        }
    }

    static func input(_ title: String, _ message: String, _ text: String?, mute: (() -> Void)? = nil) async -> String? {
        await show(title, message, mute: mute, cancelled: String?.none) { alert, finish in
            alert.addTextField { $0.text = text }
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in finish(nil) })
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { [weak alert] _ in
                finish(alert?.textFields?.first?.text ?? "")
            })
        }
    }

    private static func show<Answer: Sendable>(
        _ title: String, _ message: String, mute: (() -> Void)?, cancelled: Answer,
        fill: (UIAlertController, @escaping (Answer) -> Void) -> Void
    ) async -> Answer {
        guard let top else { return cancelled }
        let id = UUID()
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let answer = await withCheckedContinuation { (done: CheckedContinuation<Answer, Never>) in
            // Кнопку могли нажать в тот же миг, когда окно закрылось само: отвечаем один раз.
            var waiting: CheckedContinuation<Answer, Never>? = done
            let finish: (Answer) -> Void = { answer in
                waiting?.resume(returning: answer)
                waiting = nil
            }
            shown[id] = { [weak alert] in
                alert?.presentingViewController?.dismiss(animated: false)
                finish(cancelled)
            }
            fill(alert, finish)
            if let mute {
                alert.addAction(UIAlertAction(title: "Больше не показывать", style: .destructive) { _ in
                    mute()
                    finish(cancelled)
                })
            }
            top.present(alert, animated: true)
        }
        shown[id] = nil
        return answer
    }
}
