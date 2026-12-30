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
        menu.addItem(.separator())
        for action in Action.allCases {
            let key = action == .fold ? "[" : action == .unfold ? "]" : ""
            let item = menu.addItem(withTitle: action.title, action: #selector(performFolding(_:)), keyEquivalent: key)
            item.target = self
            item.tag = action.rawValue
            if !key.isEmpty { item.keyEquivalentModifierMask = [.option, .command] }
        }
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
