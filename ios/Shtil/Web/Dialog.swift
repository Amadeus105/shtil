import UIKit

/// Системные окна для вопросов со страниц.
@MainActor
enum Dialog {
    private static var top: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var controller = scene?.keyWindow?.rootViewController
        while let next = controller?.presentedViewController, !next.isBeingDismissed { controller = next }
        return controller
    }

    static func tell(_ title: String, _ message: String) async {
        guard let top else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in done.resume() })
            top.present(alert, animated: true)
        }
    }

    static func confirm(_ title: String, _ message: String, yes: String) async -> Bool {
        guard let top else { return false }
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: yes, style: .default) { _ in done.resume(returning: true) })
            top.present(alert, animated: true)
        }
    }

    static func input(_ title: String, _ message: String, _ text: String?) async -> String? {
        guard let top else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addTextField { $0.text = text }
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { [weak alert] _ in
                done.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            top.present(alert, animated: true)
        }
    }
}
