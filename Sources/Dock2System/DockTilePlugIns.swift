import AppKit
import Dock2Core

/// The icons apps draw on their Dock tiles, running or not: one the user picked in the app's own settings, as
/// Rex's and Ghostty's are, the day, Calendar's, the time, Clock's. Such an app ships a plug-in (`NSDockTilePlugIn`)
/// for the Dock to load; here each runs in a `dock2-tile` of its own (`Helpers/dock-tile`), answering for itself.
@MainActor
public final class DockTilePlugIns {
    private var hosts: [AppRef: DockTileHost] = [:]
    /// Kept when an app leaves the dock, for wherever else it is shown.
    private var pictures: [AppRef: NSImage] = [:]
    private let helper: URL?
    public var onChange: ((AppRef) -> Void)?
    /// An app's helper holds more than `mostMemory`, in bytes: said once, then each hour for as long as it does.
    public var onHeavy: ((AppRef, Int) -> Void)?
    private var saidHeavy: [AppRef: Date] = [:]
    /// Too large when last looked at.
    private var heavy: Set<AppRef> = []
    private var watch: Timer?

    /// Past it something is wrong, with the plug-in or the helper: the largest, Clock's, keeps under 180 MB, and
    /// goes to 290 at the least when what `dock2-tile` does about it fails.
    static let mostMemory = 250 << 20
    private static let watchInterval: TimeInterval = 60

    public init(helpers: URL? = NowPlaying.helperDirectory) {
        helper = helpers?.appendingPathComponent("dock2-tile")
    }

    /// What the app last drew; nil for one that draws nothing, or has gone back to its bundle's icon.
    public func picture(of app: AppRef) -> NSImage? { pictures[app] }

    /// Runs the plug-ins of `apps` and no others, each again when its app moves or is updated.
    func run(for apps: [(app: AppRef, plugIn: URL, version: String?)]) {
        guard let helper else { return }
        var wanted: [AppRef: DockTileHost] = [:]
        for (app, plugIn, version) in apps {
            if let host = hosts[app], host.plugIn == plugIn, host.version == version {
                wanted[app] = host
            } else {
                wanted[app] = DockTileHost(helper: helper, plugIn: plugIn, version: version) { [weak self] picture in
                    guard let self, picture != nil || self.pictures[app] != nil else { return }
                    self.pictures[app] = picture
                    self.onChange?(app)
                }
            }
        }
        for (app, host) in hosts where wanted[app] !== host { host.stop() }
        let new = wanted.values.filter { host in !hosts.values.contains { $0 === host } }
        hosts = wanted
        new.forEach { $0.start() }
        if hosts.isEmpty {
            watch?.invalidate()
            watch = nil
        } else if watch == nil {
            watch = Timer.scheduledTimer(withTimeInterval: Self.watchInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkMemory() }
            }
            watch?.tolerance = Self.watchInterval / 6
        }
    }

    func checkMemory(over limit: Int = mostMemory, now: Date = Date()) {
        for (app, host) in hosts {
            guard let memory = host.memory, memory > limit else {
                saidHeavy[app] = nil
                heavy.remove(app)
                continue
            }
            // Twice in a row: the first picture takes more for a moment.
            guard !heavy.insert(app).inserted else { continue }
            if let said = saidHeavy[app], now.timeIntervalSince(said) < 3600 { continue }
            saidHeavy[app] = now
            warn("the Dock tile plug-in \(host.plugIn.lastPathComponent) is using \(memory >> 20) MB")
            onHeavy?(app, memory)
        }
    }

    /// The plug-in of the app at `app`, nil for one that names none or, as Shortcuts does, one it lacks. It is among
    /// the app's plug-ins, or, as Calendar's is, its resources.
    nonisolated static func plugIn(of app: URL) -> URL? {
        let contents = app.appendingPathComponent("Contents")
        guard let name = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist"))?["NSDockTilePlugIn"] as? String else { return nil }
        return ["PlugIns", "Resources"].map { contents.appendingPathComponent("\($0)/\((name as NSString).lastPathComponent)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// One app's plug-in in its `dock2-tile`, and the pictures it sends.
@MainActor
private final class DockTileHost {
    let plugIn: URL
    let version: String?
    private let helper: URL
    private let onPicture: (NSImage?) -> Void
    private var pid: pid_t?
    /// Its stdin and stdout, held open for the helper's life: when dock2 goes, so does it.
    private var pipes: (input: FileHandle, output: FileHandle)?
    private var pending = Data()
    private var restarts = 0
    private static let mostRestarts = 3
    /// Past any picture `dock2-tile` draws: what claims more is not one.
    private static let mostBytes = 8 << 20

    init(helper: URL, plugIn: URL, version: String?, onPicture: @escaping (NSImage?) -> Void) {
        self.helper = helper
        self.plugIn = plugIn
        self.version = version
        self.onPicture = onPicture
    }

    func start() {
        let input = Pipe(), output = Pipe()
        guard let pid = spawn(input: input.fileHandleForReading, output: output.fileHandleForWriting) else { return }
        self.pid = pid
        pipes = (input.fileHandleForWriting, output.fileHandleForReading)
        pending = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.pid == pid { self?.receive(data) } } }
        }
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            var status: Int32 = 0
            waitpid(pid, &status, 0)
            exit.cancel()
            MainActor.assumeIsolated { if self?.pid == pid { self?.ended(status) } }
        }
        exit.resume()
    }

    /// What the process holds, as Activity Monitor counts it; nil while there is none.
    var memory: Int? {
        guard let pid else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { info in
            info.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? Int(info.ri_phys_footprint) : nil
    }

    /// The exit source holds itself until it has reaped the process.
    func stop() {
        guard let pid else { return }
        self.pid = nil
        pipes = nil
        kill(pid, SIGTERM)
    }

    /// A plug-in it could not load is left alone; one that crashed is tried again a few times.
    private func ended(_ status: Int32) {
        pid = nil
        pipes = nil
        let crashed = status & 0x7f != 0
        warn("the Dock tile plug-in \(plugIn.lastPathComponent) \(crashed ? "crashed (signal \(status & 0x7f))" : "did not run")")
        guard crashed, restarts < Self.mostRestarts else { return }
        restarts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { if let self, self.pid == nil { self.start() } }
        }
    }

    private func receive(_ data: Data) {
        pending.append(data)
        // A picture may have it stopped, with more already read.
        while pid != nil, pending.count >= 4 {
            let length = pending.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= Self.mostBytes else { return stop() }
            guard pending.count >= 4 + length else { return }
            let picture = Data(pending.dropFirst(4).prefix(length))
            pending = Data(pending.dropFirst(4 + length))
            if length == 0 { onPicture(nil) } else if let image = NSImage(data: picture) { onPicture(image) }
        }
    }

    private func spawn(input: FileHandle, output: FileHandle) -> pid_t? {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The app's code must not carry what dock2 was granted.
        guard Disclaim.apply(&attributes) else { return nil }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input.fileDescriptor, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output.fileDescriptor, STDOUT_FILENO)
        posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO)
        let argv = [helper.path, plugIn.path].map { strdup($0) } + [nil]
        let envp = ["HOME", "TMPDIR"].compactMap { name in LaunchEnvironment.variables[name].map { strdup("\(name)=\($0)") } } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, helper.path, &actions, &attributes, argv, envp)
        guard status == 0 else {
            warn("could not host the Dock tile plug-in \(plugIn.lastPathComponent): \(String(cString: strerror(status)))")
            return nil
        }
        return pid
    }
}
