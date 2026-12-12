import Foundation

/// The daemon's 1Password authorization as the menu bar sees it. 1Password ends it when the
/// app locks, quits or updates, and after `lifetime` at the latest, so it's shown as how long
/// it has left of that, counted from when opProxy's session was authorized.
public struct AuthWindow: Codable, Equatable {
    public let signedIn: Bool
    public let authorizedAt: Date?

    public init(signedIn: Bool, authorizedAt: Date?) {
        self.signedIn = signedIn
        self.authorizedAt = authorizedAt
    }

    /// The longest 1Password honours one authorization: one lasted between 167 and 168 hours
    /// before every call failed with "bad credentials".
    public static let lifetime: TimeInterval = 168 * 3600

    /// When `lifetime` runs out, or nil while it isn't authorized.
    public var expiresAt: Date? {
        guard signedIn, let authorizedAt else { return nil }
        return authorizedAt.addingTimeInterval(Self.lifetime)
    }

    /// How long until `lifetime` runs out (never below 0), or nil while it isn't authorized.
    public func remaining(at now: Date = Date()) -> TimeInterval? {
        expiresAt.map { max(0, $0.timeIntervalSince(now)) }
    }

    /// How long it has been authorized, or nil while it isn't.
    public func age(at now: Date = Date()) -> TimeInterval? {
        guard signedIn, let authorizedAt else { return nil }
        return max(0, now.timeIntervalSince(authorizedAt))
    }
}

extension Duration {
    /// Menu text: "11h 32m", "32m", "<1m".
    public static func long(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "<1m" }
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
