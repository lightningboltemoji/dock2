import AppKit
import Dock2Core
import Dock2Plugins
import Dock2System
import SwiftUI

/// The app: the first launch if it has not run, then the guard, the takeovers the settings ask for, and the
/// stage; everything given back on the way out.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private let lock: InstanceLock
    private let settings: SettingsStore
    private let guardKeeper = GuardKeeper()
    private let running = RunningApps()
    /// The running apps' windows, and what the hidden system Dock shows — badges, minimised windows —
    /// through Accessibility.
    private let windows = AppWindows()
    private let dockItems = SystemDockItems()
    /// Every app's icon as dock2 shows it, the user's own among them (`[icons]`).
    private let apps = AppDirectory(picture: PictureIconImage.image,
                                    filesTile: { IconImages.plated(symbol: "folder", color: .violet, size: 128) })
    private let catalog = AppCatalog()
    private let usage = Usage()
    private let picks = PicksStore()
    /// Files' operations, which carry on with the panel dismissed.
    private let operations = FileOperations()
    private var clipboard: ClipboardController?
    private var shortcuts: GlobalShortcuts?
    private var summonButton: SummonButton?
    private var plugins: PluginsController?
    private var search: SearchController?
    private var takeovers: Takeovers?
    private var stage: Stage?
    private var dock: DockController?
    private var panel: PanelController?
    private var interaction: InteractionController?
    private var pointer: PointerMonitor?
    private var observations: [SettingsObservation] = []
    /// The control socket other processes drive dock2 through (`ControlRouter`).
    private var control: ControlServer?
    private var router: ControlRouter?
    private var settingsWindow: SettingsWindowController?
    private var onboarding: NSWindow?
    private var onboardingClose: NSObjectProtocol?
    /// Settings and the first launch: while either is open dock2 is a regular app.
    private var ordinaryWindows: Set<String> = []
    private var signalSources: [DispatchSourceSignal] = []
    private var observers: [NSObjectProtocol] = []

    /// `lock` is held for the controller's life: it is what makes the journal this process's.
    public init(lock: InstanceLock) {
        self.lock = lock
        settings = .standard()
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(settings: #selector(openSettings), target: self)
        watchIcons()
        // For development: dock2 in one appearance whatever the system's, to check the other without
        // changing the Mac's.
        if let look = LaunchEnvironment.variables["DOCK2_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
        }
        handleSignals()
        // Reading the journal changes nothing; a run that died left the user's state in it.
        let takeovers = Takeovers()
        self.takeovers = takeovers
        if settings[Settings.onboarded] {
            start()
        } else {
            // Nothing is taken over before the first launch ends, so anything held is a dead run's.
            takeovers.release(allBut: [])
            showFirstLaunch(firstRun: true)
        }
    }

    private func startControl(stage: Stage, interaction: InteractionController, panel: PanelController, dock: DockController) {
        let debug = LaunchEnvironment.isDebug
        let router = ControlRouter(debug: debug, stage: stage, interaction: interaction, panel: panel, dock: dock)
        let control = ControlServer { [weak router] command in router?.reply(to: command) ?? .failed("dock2 is quitting") }
        do {
            try control.start()
            if debug { note("debug commands on at \(control.path)") }
        } catch {
            warn("no control socket: \(error)")
        }
        self.router = router
        self.control = control
    }

    public func applicationWillTerminate(_ notification: Notification) {
        settings.flush()
        control?.stop()
        plugins?.host.stopAll()
        guardKeeper.stop()
        guard let takeovers else { return }
        let held = !takeovers.journal.entries.isEmpty
        let kept = takeovers.releaseAll()
        if !kept.isEmpty {
            warn("could not give back \(kept.map(\.description).joined(separator: ", ")); the guard tries again as dock2 exits")
        } else if held {
            note("gave back the system Dock and every takeover")
        }
    }

    /// dock2 proper: the guard, then the takeovers, then the stage.
    private func start() {
        guard stage == nil, let takeovers else { return }
        // The guard first, so there is never a moment something is taken over and nothing will give it back.
        guardKeeper.start()
        let wanted: Set<TakeoverID> = Set([.systemDock] + (GlobalShortcuts.takesSpotlight(settings) ? [GlobalShortcuts.spotlight] : [])
                                          + (takesFileViewer ? [.fileViewer] : []))
        takeovers.release(allBut: wanted)
        for id in wanted.sorted() {
            do {
                try takeovers.engage(id)
            } catch {
                warn("could not journal \(id), so it is left alone: \(error.localizedDescription)")
            }
        }

        let stage = Stage(screen: NSScreen.screens.first ?? NSScreen.main!)
        self.stage = stage
        let dock = DockController(stage: stage, settings: settings, running: running, apps: apps, windows: windows, dockItems: dockItems)
        self.dock = dock
        dock.onQuit = { NSApp.terminate(nil) }
        dock.onOpenSettings = { [weak self] in self?.openSettings() }
        dock.onChangeIcon = { [weak self] key in self?.showSettings(at: .icons, icon: key) }
        dock.start()
        let panel = PanelController(stage: stage)
        self.panel = panel
        settings.onUnreadable = { [weak panel] problem in panel?.notice("config.toml can't be read: line \(problem.line), \(problem.message)") }
        settings.onRefused = { [weak panel] problem in panel?.notice("Not saved: config.toml has a mistake on line \(problem.line)") }
        if let problem = settings.unreadable { settings.onUnreadable?(problem) }
        apps.onHeavyIcon = { [weak panel] name, bytes in panel?.notice("Drawing \(name)'s icon is using \(bytes >> 20) MB of memory") }
        panel.form = settings[Settings.fieldForm]
        observations.append(settings.observe(Settings.fieldForm) { [weak panel] form in panel?.form = form })
        let interaction = InteractionController(stage: stage, panel: panel, dock: dock, settings: settings)
        self.interaction = interaction
        interaction.onOpenSettings = { [weak self] in self?.openSettings() }
        interaction.start()
        // An app moved or updated: its tile and its results find it as it is now.
        catalog.onChange = { [weak self] in
            guard let self, self.apps.forgetChanged(self.catalog.apps) else { return }
            self.dock?.relayout(motion: nil)
        }
        catalog.start()
        let files = FilesScreen(operations: operations, settings: settings, apps: apps)
        operations.observe { [weak dock, weak operations] in dock?.setFilesProgress(operations?.fraction(olderThan: FilesBanner.delay)) }
        interaction.files = files
        dock.onFiles = { [weak interaction] folder, urls in interaction?.showFiles(revealing: urls, at: folder) }
        dock.onOpenedApp = { [usage] app in usage.record(AppsSource.id(app)) }
        let clipboard = ClipboardController(settings: settings)
        self.clipboard = clipboard
        clipboard.notice = { [weak panel] text in panel?.notice(text) }
        clipboard.start()
        interaction.clipboard = clipboard
        let pluginStore = PluginStore(settings: settings, development: LaunchEnvironment.isDebug ? PluginStore.developmentPlugins : nil)
        let plugins = PluginsController(host: PluginHost(store: pluginStore, nowPlaying: NowPlaying()), dock: dock, panel: panel,
                                        settings: settings)
        plugins.interaction = interaction
        interaction.onUserMovedOn = { [weak plugins] in plugins?.host.userMovedOn() }
        self.plugins = plugins
        let actions = ResultActions(dock: dock, settings: settings, running: running, apps: apps,
                                    openSettings: { [weak self] in self?.openSettings() },
                                    showInFiles: { [weak interaction] urls in interaction?.showFiles(revealing: urls) },
                                    quickLook: { [weak interaction] url in interaction?.showQuickLook(url) },
                                    clipboard: clipboard,
                                    openClipboardHistory: { [weak interaction] in interaction?.showClipboardHistory() },
                                    plugins: plugins)
        let builtIn: [SearchSource] = [CalculatorSource(), AppsSource(catalog: catalog, running: running, usage: usage), CommandsSource(usage: usage),
                                       PluginCommandsSource(store: pluginStore, usage: usage),
                                       ClipboardSource(clipboard: clipboard, settings: settings), FilesSource(settings: settings)]
        // A section for each plugin that answers search, in the order they are installed.
        let withPlugins = { [weak plugins, settings] () -> [SearchSource] in
            guard let plugins else { return builtIn }
            let answering = pluginStore.plugins.filter { $0.manifest.results != nil }.ordered(by: settings[Settings.pluginOrder])
            return builtIn + answering.enumerated().map { order, plugin in
                PluginResultsSource(plugin: plugin, order: order, plugins: plugins)
            }
        }
        let search = SearchController(sources: withPlugins(), panel: panel, dock: dock, picks: picks, usage: usage, actions: actions)
        pluginStore.onChange = { [weak search, weak self] in
            search?.sources = withPlugins()
            self?.shortcuts?.apply()
        }
        observations.append(settings.observe(Settings.pluginOrder) { [weak search] _ in search?.sources = withPlugins() })
        search.isOff = { [settings] section in settings[Settings.searchSourcesOff].contains(section.title) }
        // `dock2 plugin install` and `remove`, from a terminal.
        observers.append(DistributedNotificationCenter.default().addObserver(forName: PluginStore.changedNotification, object: nil,
                                                                             queue: .main) { [weak plugins] note in
            guard let id = note.userInfo?[PluginStore.pluginKey] as? String else { return }
            MainActor.assumeIsolated { plugins?.host.changedElsewhere(id) }
        })
        self.search = search
        search.fileAccess = { [settings] in settings[Settings.fileAccess] }
        observers.append(NotificationCenter.default.addObserver(forName: FileAccess.foldersChanged, object: nil, queue: .main) { [weak search, weak interaction] _ in
            MainActor.assumeIsolated { search?.requery(now: interaction?.views?.top == nil) }
        })
        // Learned off the main thread from launch, so Files' first look finds macOS's answers known.
        if settings[Settings.fileAccess] == .folders, !FileAccess.hasFullDiskAccess { _ = FileAccess.refused }
        search.notes = { [settings] in
            guard !FileAccess.hasFullDiskAccess else { return [:] }
            guard settings[Settings.fileAccess] == .folders else { return [.files: "Not searched: Desktop, Documents and Downloads"] }
            // Asked about each: what macOS refused, by name, and other apps' data.
            let refused = FileAccess.protectedFolders.filter(FileAccess.refused.contains).map(\.lastPathComponent)
            return [.files: "Not searched: " + (refused + ["other apps' data"]).joined(separator: ", ")]
        }
        search.onNote = { [weak self] _ in self?.showSettings(at: .permissions) }
        let views = ViewsController(panel: panel)
        views.onTop = { [weak dock] screen in dock?.setOpen(screen?.tile) }
        dock.onCloseOpen = { [weak interaction] in interaction?.popView() }
        interaction.views = views
        interaction.search = search
        let pointer = PointerMonitor()
        pointer.onMove { [weak dock, weak panel] point, window in
            dock?.pointerMoved(to: point, over: window)
            panel?.pointerMoved(to: point, over: window)
        }
        self.pointer = pointer
        startControl(stage: stage, interaction: interaction, panel: panel, dock: dock)
        stage.show()
        plugins.host.startTiles()
        let shortcuts = GlobalShortcuts(settings: settings, takeovers: takeovers, plugins: pluginStore) { [weak interaction, weak plugins, weak dock] action in
            switch action {
            case .summon: interaction?.summon()
            case .clipboardHistory: interaction?.toggleClipboardHistory()
            case .files: dock?.useFilesTile()
            case .command(let plugin, let command): plugins?.runCommand(command, of: plugin)
            }
        }
        self.shortcuts = shortcuts
        shortcuts.start()
        if SummonButton.isWanted {
            summonButton = SummonButton(screen: stage.screen) { [weak interaction] in interaction?.summon() }
        }
        applyLoginItem()
        observations.append(settings.observe(Settings.openAtLogin) { [weak self] _ in self?.applyLoginItem() })
        observations.append(settings.observe(Settings.showInFinderTakeover) { [weak self] _ in self?.applyFileViewer() })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let stage = self.stage else { return }
                stage.move(to: NSScreen.screens.first ?? stage.screen)
                self.dock?.relayout(motion: nil)
                self.summonButton?.place(on: stage.screen)
            }
        })
        // Sent while dock2 was starting: "Show in Finder" launched it.
        let early = pendingReveal
        pendingReveal = []
        if !early.isEmpty { application(NSApp, open: early) }
    }

    // MARK: - "Show in Finder"

    /// Only an app LaunchServices knows by dock2's identifier can be named the file viewer: a build run
    /// from a terminal would leave every app's "Show in Finder" going nowhere.
    private var takesFileViewer: Bool {
        settings[Settings.showInFinderTakeover] && Bundle.main.bundleIdentifier == Dock2Identity.bundleIdentifier
    }

    private func applyFileViewer() {
        guard let takeovers else { return }
        if takesFileViewer {
            do {
                try takeovers.engage(.fileViewer)
            } catch {
                warn("could not journal the file viewer, so Show in Finder is left to Finder: \(error.localizedDescription)")
            }
        } else if takeovers.holds(.fileViewer) {
            takeovers.release(.fileViewer)
        }
    }

    /// "Show in Finder" from any app, once dock2 is the file viewer: every item it is sent is a reveal —
    /// kept until dock2 has started, when the reveal is what launched it, since AppKit sends it first.
    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let interaction else {
            pendingReveal += urls.filter(\.isFileURL)
            return
        }
        guard takeovers?.holds(.fileViewer) == true else { return }
        interaction.reveal(urls.filter(\.isFileURL))
    }

    private var pendingReveal: [URL] = []

    // MARK: - The first launch

    /// The first launch's sequence. On a first run its last page copies the system Dock and starts dock2;
    /// run again from Settings it applies only the choices, and shows dock2's own dock.
    private func showFirstLaunch(firstRun: Bool) {
        guard onboarding == nil, let takeovers else { return }
        let system = SystemDockSettings.read(takeovers.usersDockPreference)
        // What the config file already says wins over the system Dock's: another Mac's, or the person's own.
        var shown = system
        if !firstRun || settings.isWritten(Settings.pinned) { shown.pinned = settings[Settings.pinned] }
        if !firstRun || settings.isWritten(Settings.tileSize) { shown.tileSize = settings[Settings.tileSize] }
        if !firstRun || settings.isWritten(Settings.autohide) { shown.autohide = settings[Settings.autohide] }
        let icons = [apps.filesIcon] + shown.pinned.compactMap { apps.entry($0)?.icon }
        let initial = OnboardingChoices(summon: settings[Settings.summon], fileAccess: settings[Settings.fileAccess],
                                        showInFinder: settings[Settings.showInFinderTakeover], clipboard: settings[Settings.clipboardHistory],
                                        openAtLogin: settings.isWritten(Settings.openAtLogin) ? settings[Settings.openAtLogin] : LoginItem.isEnabled)
        let view = OnboardingView(dock: shown, initial: initial, preview: { DockPreview(icons: icons, tileSize: shown.tileSize) },
                                  finish: { [weak self] choices in self?.finishFirstLaunch(choices, copying: firstRun ? system : nil) },
                                  quit: { [weak self] in firstRun ? NSApp.terminate(nil) : self?.onboarding?.close() })
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Welcome to Dock2"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentViewController?.view.fittingSize ?? NSSize(width: 620, height: 440))
        window.center()
        onboarding = window
        onboardingClose = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onboarding = nil
                self.onboardingClose.map(NotificationCenter.default.removeObserver)
                self.onboardingClose = nil
                self.setOrdinaryWindow("onboarding", open: false)
                // Closed before its end on a first run: nothing changed, so dock2 has nothing to do.
                if firstRun, !self.settings[Settings.onboarded] { NSApp.terminate(nil) }
            }
        }
        setOrdinaryWindow("onboarding", open: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finishFirstLaunch(_ choices: OnboardingChoices, copying system: SystemDockSettings?) {
        if let system {
            system.copy(into: settings)
            note("copied the system Dock's settings: \(settings[Settings.pinned].count) apps, tile size \(settings[Settings.tileSize])")
        }
        settings[Settings.summon] = choices.summon
        settings[Settings.fileAccess] = choices.fileAccess
        settings[Settings.showInFinderTakeover] = choices.showInFinder
        settings[Settings.clipboardHistory] = choices.clipboard
        settings[Settings.openAtLogin] = choices.openAtLogin
        settings[Settings.onboarded] = true
        onboarding?.close()
        start()
        // Sent to System Settings for Full Disk Access: dock2 says when it lands.
        if choices.fileAccess == .fullDisk, !FileAccess.hasFullDiskAccess {
            FileAccess.awaitFullDiskAccess { [weak self] in self?.panel?.notice("Dock2 can see all your files now") }
        }
    }

    /// Open at login is the config file's to say, applied at every launch and on every change, both ways. A run
    /// from `.build` has no bundle to register.
    private func applyLoginItem() {
        guard Bundle.main.bundleIdentifier == Dock2Identity.bundleIdentifier else { return }
        let wanted = settings[Settings.openAtLogin]
        guard LoginItem.isEnabled != wanted else { return }
        if let error = LoginItem.set(wanted) { warn("could not \(wanted ? "open" : "stop opening") at login: \(error)") }
    }

    // MARK: - Icons

    /// The icons the user gave tiles, from launch, before the first launch's preview draws one: a change
    /// draws the dock again, as an app updated in place does.
    private func watchIcons() {
        IconImages.apps = apps
        apps.setIcons(settings.icons, base: settings.file.folder)
        apps.onIconsChange = { [weak self] in self?.dock?.relayout(motion: nil) }
        observations.append(settings.observeIcons { [weak self] icons in
            guard let self else { return }
            self.apps.setIcons(icons, base: self.settings.file.folder)
        })
    }

    // MARK: - Settings

    @objc func openSettings() {
        showSettings(at: nil)
    }

    /// Opens Settings, at `section` if given — and at Icons, `icon`'s row with its choices open.
    private func showSettings(at section: SettingsView.Section?, icon: TileIconKey? = nil) {
        let controller = settingsWindow ?? {
            let actions = SettingsActions(quit: { NSApp.terminate(nil) },
                                          runFirstLaunch: { [weak self] in self?.showFirstLaunch(firstRun: false) },
                                          collectLogs: { Self.collectLogs() },
                                          clearClipboard: { [weak self] in self?.clipboard?.clear() },
                                          clipboardUnsaved: { [weak self] in self?.clipboard?.isUnsaved ?? false },
                                          plugins: plugins.map { PluginsModel(host: $0.host) }, picks: picks,
                                          shortcuts: shortcuts?.status ?? ShortcutStatus(), apps: apps,
                                          dockApps: { [weak self] in self?.dock?.appsOnDock ?? self?.settings[Settings.pinned] ?? [] })
            let controller = SettingsWindowController(model: SettingsModel(store: settings), actions: actions)
            controller.onVisibilityChange = { [weak self] open in self?.setOrdinaryWindow("settings", open: open) }
            return controller
        }()
        settingsWindow = controller
        if let interaction { interaction.handOver { controller.show(section, icon: icon) } } else { controller.show(section, icon: icon) }
    }

    /// dock2 has a menu bar and a place in ⌘⇥ exactly while an ordinary window is open.
    private func setOrdinaryWindow(_ name: String, open: Bool) {
        if open { ordinaryWindows.insert(name) } else { ordinaryWindows.remove(name) }
        let policy: NSApplication.ActivationPolicy = ordinaryWindows.isEmpty ? .accessory : .regular
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if policy == .regular { NSApp.activate(ignoringOtherApps: true) }
    }

    /// The last day of dock2's log, in `~/Library/Logs/dock2`, shown in Finder.
    private static func collectLogs() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/dock2")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let file = folder.appendingPathComponent("dock2-\(stamp).log")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["show", "--last", "1d", "--style", "compact", "--predicate", "subsystem == \"\(Dock2Identity.bundleIdentifier)\""]
        process.standardOutput = handle
        process.terminationHandler = { _ in
            try? handle.close()
            DispatchQueue.main.async { MainActor.assumeIsolated { FileViewerTakeover.showInFinder([file]) } }
        }
        do { try process.run() } catch { warn("could not collect logs: \(error.localizedDescription)") }
    }

    // MARK: - Signals

    /// Ctrl-C, `kill` and a hangup quit the way Quit does, which gives everything back.
    private func handleSignals() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signalSources.append(source)
        }
    }
}
