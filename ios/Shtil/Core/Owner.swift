import LocalAuthentication

/// Проверка, что телефон в руках у владельца.
@MainActor
enum Owner {
    static func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            // Без код-пароля на iPhone проверять нечем: иначе вкладки остались бы запертыми навсегда.
            return problem?.code == LAError.Code.passcodeNotSet.rawValue
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
