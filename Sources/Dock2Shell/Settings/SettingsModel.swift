import Dock2Core
import Dock2System
import Observation
import SwiftUI

/// The store is observable, so a view redraws on any change, whether from the window, the dock's menu or the file.
@MainActor
final class SettingsModel {
    let store: SettingsStore

    init(store: SettingsStore) {
        self.store = store
    }

    func binding<Value>(_ key: SettingKey<Value>) -> Binding<Value> {
        Binding(get: { [store] in store[key] }, set: { [store] value in store[key] = value })
    }

    subscript<Value>(key: SettingKey<Value>) -> Value {
        store[key]
    }
}
