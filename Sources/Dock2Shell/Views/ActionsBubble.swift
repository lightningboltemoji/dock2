import AppKit
import Dock2Core

enum ViewActions {
    case submit(String, run: () -> Void)
    /// `perform` runs an action on its item.
    case menu(ActionSet, perform: (ActionNode, String?) -> Void)
}

@MainActor
final class ActionsBubble: BarMenu {
    private var offers: ViewActions?
    private var targets: [Int: (ActionNode, String?)] = [:]

    init() {
        super.init(edge: .bottom, chord: Chord("cmd+k")!)
        onChoose = { [weak self] index in
            guard let self, let (node, item) = self.targets[index], case .menu(_, let perform) = self.offers else { return }
            perform(node, item)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setOffers(_ offers: ViewActions?) {
        self.offers = offers
        switch offers {
        case .submit(let title, let run):
            onPillClick = run
            setEntries([])
            setPill(title: title, key: "⌘↩")
        case .menu(let set, _):
            onPillClick = nil
            setEntries(entries(for: set))
            setPill(title: set.isEmpty ? nil : "Actions", key: "⌘K")
        case nil:
            onPillClick = nil
            setEntries([])
            setPill(title: nil, key: "")
        }
    }

    private func entries(for set: ActionSet) -> [Entry] {
        var entries: [Entry] = []
        targets = [:]
        func add(_ actions: [ActionNode], item: String?, primary: Bool) {
            for (index, node) in actions.enumerated() {
                let chord = Chord(node.key) ?? (primary ? Chord(index == 0 ? "return" : index == 1 ? "cmd+return" : nil) : nil)
                targets[entries.count] = (node, item)
                entries.append(.item(Item(id: node.id, title: node.title, icon: node.icon, chord: chord, destructive: node.destructive == true)))
            }
        }
        add(set.items, item: set.item, primary: true)
        if !set.items.isEmpty, !set.view.isEmpty { entries.append(.separator) }
        add(set.view, item: nil, primary: set.items.isEmpty)
        return entries
    }
}
