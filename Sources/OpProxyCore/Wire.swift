import Foundation

/// Shim → daemon, one JSON line.
public struct ProxyRequest: Codable {
    /// The agent session the caller's environment claims, if any. The daemon decides from
    /// the process tree whether an agent is really behind the call.
    public let session: AgentSession?
    /// The caller's variables that the configured label command asked for. Display only.
    public let labelEnvironment: [String: String]?
    /// The caller's exact argv (after `op`); this is what an approval covers. The daemon
    /// derives routing from it itself and never trusts the client's view of it.
    public let argv: [String]
    public let env: [String: String]
    public let cwd: String
    /// An item write's JSON template, which the shim read from its stdin or `--template` file
    /// (`OpCommand.inputSource`). It holds secrets: never logged, never in a passthrough notice.
    public let input: Data?

    public init(session: AgentSession?, labelEnvironment: [String: String]?, argv: [String], env: [String: String], cwd: String,
                input: Data? = nil) {
        self.session = session
        self.labelEnvironment = labelEnvironment
        self.argv = argv
        self.env = env
        self.cwd = cwd
        self.input = input
    }

    /// `OP_*` variables that only change `op`'s output or account selection. Anything that
    /// could redirect its config, auth or plugins (OP_CONFIG_DIR, OP_BIOMETRIC_UNLOCK_ENABLED,
    /// …) is dropped. Credentials that bypass the desktop app never reach the daemon: the
    /// shim passes those invocations straight through.
    public static let forwardedVariables: Set<String> = [
        "OP_ACCOUNT", "OP_FORMAT", "OP_ISO_TIMESTAMPS", "OP_INCLUDE_ARCHIVE", "OP_CACHE", "OP_DEBUG",
    ]

    public static func forwardedEnvironment(_ env: [String: String]) -> [String: String] {
        env.filter { forwardedVariables.contains($0.key) }
    }

    public static func bypassesDesktopApp(_ env: [String: String]) -> Bool {
        env.keys.contains { $0 == "OP_SERVICE_ACCOUNT_TOKEN" || $0 == "OP_CONNECT_TOKEN" || $0.hasPrefix("OP_SESSION_") }
    }
}

/// Daemon → shim, one JSON document then EOF.
public struct ProxyResponse: Codable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    /// The daemon won't vouch for this caller; the shim should exec the real `op` instead.
    public let passthrough: Bool?

    public init(exitCode: Int32, stdout: Data, stderr: Data, passthrough: Bool? = nil) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.passthrough = passthrough
    }

    public static let usePassthrough = ProxyResponse(exitCode: 0, stdout: Data(), stderr: Data(), passthrough: true)

    public static func failure(_ message: String) -> ProxyResponse {
        ProxyResponse(exitCode: 1, stdout: Data(), stderr: Data(("[ERROR] opProxy: " + message + "\n").utf8))
    }
}

/// Everything the daemon's socket accepts: a proxied `op` call or a control command.
public enum DaemonMessage: Codable {
    case proxy(ProxyRequest)
    /// Replies with `DaemonStatus`.
    case status
    /// Authorizes a fresh 1Password session and switches to it; replies with `DaemonStatus`.
    case refresh
    /// Opens the iPhone pairing QR code on the Mac; replies with `DaemonStatus`, whose error
    /// says why not.
    case pairPhone
    /// Opens the Setup window; replies with `DaemonStatus`.
    case showSetup
    /// Sent by the shim just before it execs the real `op`, so the log records the call and a
    /// 1Password prompt it raises can be framed with who asked. Replies `{}` once recorded.
    case passedThrough(PassthroughNotice)
}

public struct PassthroughNotice: Codable {
    public let request: ProxyRequest
    /// The shim's reason. The daemon prefers its own, from argv; this one only covers what it
    /// can't see (credentials in the caller's environment).
    public let reason: String

    public init(request: ProxyRequest, reason: String) {
        self.request = request
        self.reason = reason
    }
}

public struct DaemonStatus: Codable {
    public let auth: AuthWindow
    public let activeApprovals: Int
    /// Set when a refresh failed, e.g. the 1Password prompt was cancelled.
    public let error: String?

    public init(auth: AuthWindow, activeApprovals: Int, error: String?) {
        self.auth = auth
        self.activeApprovals = activeApprovals
        self.error = error
    }
}
