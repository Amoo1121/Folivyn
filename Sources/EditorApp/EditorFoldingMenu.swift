import AppKit
import EditorUI

@MainActor
final class EditorFoldingMenu: NSObject, NSMenuItemValidation {
    typealias Action = FoldingTextView.FoldAction
    private weak var documents: DocumentTabs?

    init(documents: DocumentTabs) {
        self.documents = documents
    }

    func install(in menu: NSMenu) {
        func add(_ action: Action, _ title: L10n.Key, _ key: String = "") {
            let item = menu.addItem(withTitle: L10n.text(title), action: #selector(performFolding(_:)), keyEquivalent: key)
            item.target = self
            item.tag = action.rawValue
            if !key.isEmpty { item.keyEquivalentModifierMask = [.option, .command] }
        }
        menu.addItem(.separator())
        add(.fold, .fold, "[")
        add(.unfold, .unfold, "]")
        add(.levelOne, .foldLevelOne)
        add(.levelTwo, .foldLevelTwo)
        add(.foldAll, .foldAll)
        add(.unfoldAll, .unfoldAll)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = Action(rawValue: item.tag) else { return false }
        return documents?.visibleSourceForViewMenu?.canPerformFold(action) == true
    }

    @objc private func performFolding(_ sender: NSMenuItem) {
        guard let action = Action(rawValue: sender.tag) else { return }
        documents?.visibleSourceForViewMenu?.performFold(action)
    }
}
