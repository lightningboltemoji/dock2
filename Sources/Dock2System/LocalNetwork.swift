import Dock2Core
import Foundation
import Network

/// Whether macOS lets dock2 reach the local network ([permissions](product/system/permissions.md)). macOS keeps
/// the switch to itself and answers a Bonjour browse either way; only a connection's path is refused.
@MainActor
public final class LocalNetwork {
    public enum Access: Sendable, Equatable {
        case allowed
        /// Switched off, or the prompt not yet answered.
        case denied
    }

    /// nil until the path is known, and while there is no network to tell by.
    public private(set) var access: Access?
    public var onChange: (() -> Void)?
    private var connection: NWConnection?

    public init() {}

    /// Held open, a UDP connection to the mDNS group, which sends nothing: its path follows the switch and the
    /// prompt's answer. The first raises macOS's prompt, which `settings` remembers.
    public func watch(settings: SettingsStore) {
        guard connection == nil else { return }
        settings[Settings.askedLocalNetwork] = true
        let connection = NWConnection(to: .hostPort(host: "224.0.0.251", port: 5353), using: .udp)
        connection.pathUpdateHandler = { [weak self] path in
            let access: Access? = path.status == .satisfied ? .allowed : path.unsatisfiedReason == .localNetworkDenied ? .denied : nil
            MainActor.assumeIsolated { self?.update(access) }
        }
        connection.start(queue: .main)
        self.connection = connection
    }

    public func stop() {
        connection?.cancel()
        connection = nil
    }

    /// For development, `DOCK2_LOCAL_NETWORK=off` reads as switched off: a terminal that runs dock2, or a VM,
    /// lets it onto the network either way.
    private func update(_ access: Access?) {
        let access = LaunchEnvironment.variables["DOCK2_LOCAL_NETWORK"] == "off" ? .denied : access
        guard access != self.access else { return }
        self.access = access
        onChange?()
    }

    /// Privacy & Security, where Local Network is a row: its own pane has no address to open it by.
    public static let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security")!
}
