import Foundation
import Network

/// The file servers the local network announces over Bonjour, for Files' Network. macOS answers it whether or
/// not dock2 may reach them: `LocalNetwork` says that.
@MainActor
public final class NetworkBrowser {
    /// `smb://<instance>._smb._tcp.local`, the host a share mounted from one is remounted by.
    public private(set) var servers: [URL] = []
    public var onChange: (() -> Void)?
    private var browser: NWBrowser?

    public init() {}

    public func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: "local."), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let servers = Set(results.compactMap { result -> URL? in
                guard case .service(let name, let type, let domain, _) = result.endpoint else { return nil }
                let host = [name, type, domain].map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: ".")
                return Servers.url(host: host)
            })
            MainActor.assumeIsolated {
                guard let self else { return }
                self.servers = servers.sorted { Servers.name(of: $0).localizedStandardCompare(Servers.name(of: $1)) == .orderedAscending }
                self.onChange?()
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        servers = []
    }
}
