import Foundation

/// The Symaira Vault session as the agent's `vault.status` reports it.
///
/// Cockpit only shows it: Vault owns the Touch ID prompt and locks the session
/// again on its own when ``expiresInS`` runs out. `nil` there means Vault did
/// not say (an older `symvault`), which the HUD shows as "Unlocked" rather
/// than as a guessed countdown.
public struct VaultSession: Codable, Sendable, Equatable {
    public let unlocked: Bool
    public let expiresInS: Int?
    /// Vault's reason for a locked answer, when it gave one.
    public let message: String?

    public init(unlocked: Bool, expiresInS: Int?, message: String? = nil) {
        self.unlocked = unlocked
        self.expiresInS = expiresInS
        self.message = message
    }

    /// The time until Vault locks again, rounded down to the minute:
    /// `7 h 12 min`, `45 min`, `< 1 min`. `nil` when locked or unknown.
    public var remainingText: String? {
        guard unlocked, let seconds = expiresInS else { return nil }
        return Self.remainingText(seconds: seconds)
    }

    public static func remainingText(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let hours = minutes / 60
        if hours > 0 { return L("%d h %d min", hours, minutes % 60) }
        if minutes > 0 { return L("%d min", minutes) }
        return L("< 1 min")
    }
}
