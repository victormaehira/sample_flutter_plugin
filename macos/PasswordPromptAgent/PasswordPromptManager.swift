import AppKit
import Combine
import Foundation

final class PasswordPromptManager: ObservableObject {
    @Published var errorMessage: String?
    @Published var isVerifying = false

    static var initialError: String?

    static let passwordProvided = Notification.Name("br.com.certisign.signtoken.passwordProvided")
    static let passwordCancelled = Notification.Name("br.com.certisign.signtoken.passwordCancelled")

    init() {
        errorMessage = Self.initialError
    }

    func submitPassword(_ password: String, otp: String) {
        isVerifying = true
        let payload: [String: String] = ["password": password, "otp": otp]
        let jsonString = (try? JSONSerialization.data(withJSONObject: payload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? password
        DistributedNotificationCenter.default().postNotificationName(
            Self.passwordProvided,
            object: jsonString,
            userInfo: nil,
            deliverImmediately: true
        )
        // Pequeno delay para garantir que a notificação foi entregue antes do processo morrer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.terminate(nil)
        }
    }

    func cancel() {
        DistributedNotificationCenter.default().postNotificationName(
            Self.passwordCancelled,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.terminate(nil)
        }
    }
}
