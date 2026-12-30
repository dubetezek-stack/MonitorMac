import Foundation
import LocalAuthentication

@MainActor
enum BiometricAuth {
    static var isTouchIDAvailable: Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            return false
        }
        return ctx.biometryType == .touchID
    }

    static var preferredAuthLabel: String {
        if isTouchIDAvailable {
            return "Touch ID"
        }
        let ctx = LAContext()
        if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometricsOrWatch, error: nil) {
            return "Touch ID / Apple Watch"
        }
        return "Senha do macOS"
    }

    static func authenticate(reason: String) async -> Result<Void, Error> {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancelar"
        ctx.localizedFallbackTitle = "Usar Senha"
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if ok {
                return .success(())
            }
            return .failure(NSError(
                domain: "MonitorMacAuth",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Autenticação não concluída."]
            ))
        } catch {
            return .failure(error)
        }
    }

    static func isUserCancelled(_ error: Error) -> Bool {
        let nsErr = error as NSError
        guard nsErr.domain == LAErrorDomain, let code = LAError.Code(rawValue: nsErr.code) else {
            return false
        }
        switch code {
        case .userCancel, .appCancel, .systemCancel:
            return true
        default:
            return false
        }
    }
}
