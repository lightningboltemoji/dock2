import Dock2Core
import Dock2System

extension SettingsStore {
    /// The pinned and sidelined apps, read and written together: an app is in one list at most. One listed by a
    /// path is the app `apps` finds there, and is written back as its path.
    subscript(dockChoices apps: AppDirectory) -> DockChoices {
        get { DockChoices(pinned: self[Settings.pinned].map(apps.resolve), sidelined: self[Settings.sidelined].map(apps.resolve)) }
        set {
            self[Settings.pinned] = newValue.pinned
            self[Settings.sidelined] = newValue.sidelined
        }
    }
}
