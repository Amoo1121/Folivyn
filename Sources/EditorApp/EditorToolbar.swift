import AppKit
import EditorUI

@MainActor
final class EditorToolbar: NSObject, NSToolbarDelegate {
    private enum Item {
        static let name = NSToolbarItem.Identifier("window-name")
        static let open = NSToolbarItem.Identifier("open-file")
        static let mode = NSToolbarItem.Identifier("document-view")
        static let find = NSToolbarItem.Identifier("find-source")
        static let reload = NSToolbarItem.Identifier("reload-file")
        static let save = NSToolbarItem.Identifier("save-file")
    }

    let bar = NSToolbar(identifier: "Folivyn")
    let save = NSToolbarItem(itemIdentifier: Item.save)
    let reload = NSToolbarItem(itemIdentifier: Item.reload)
    let find = NSToolbarItem(itemIdentifier: Item.find)
    private let open = NSToolbarItem(itemIdentifier: Item.open)
    private let name = NSToolbarItem(itemIdentifier: Item.name)
    private let mode = NSToolbarItem(itemIdentifier: Item.mode)
    let viewMode = NSSegmentedControl()

    init(target: EditorApplication) {
        super.init()
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.allowsUserCustomization = false
        bar.autosavesConfiguration = false
        let brand = NSTextField(labelWithString: L10n.appName)
        brand.font = .systemFont(ofSize: 14, weight: .semibold)
        brand.textColor = EditorTheme.ink
        brand.sizeToFit()
        if let mark = FolivynArtwork.imageView(side: 24) {
            let stack = NSStackView(views: [mark, brand])
            stack.spacing = 5
            stack.setFrameSize(stack.fittingSize)
            name.view = stack
        } else {
            name.view = brand
        }
        name.label = L10n.appName
        name.visibilityPriority = .low
        name.autovalidates = false
        name.isBordered = false

        func configure(_ item: NSToolbarItem, _ icon: String, _ title: L10n.Key, _ shortcut: String, _ action: Selector) {
            item.label = L10n.text(title)
            item.paletteLabel = item.label
            item.toolTip = item.label + "  " + shortcut
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: item.label)
            item.target = target
            item.action = action
            item.autovalidates = false
            item.isBordered = true
            item.isEnabled = true
        }
        configure(open, "folder", .open, "⌘O", #selector(EditorApplication.openDocument))
        configure(find, "magnifyingglass", .find, "⌘F", #selector(EditorApplication.findSource))
        configure(reload, "arrow.clockwise", .reloadFromDisk, "⌘R", #selector(EditorApplication.reloadDocument))
        configure(save, "square.and.arrow.down", .save, "⌘S", #selector(EditorApplication.saveDocument))

        viewMode.segmentCount = 2
        viewMode.trackingMode = .selectOne
        viewMode.segmentStyle = .automatic
        viewMode.setLabel(L10n.text(.sourceView), forSegment: 0)
        viewMode.setImage(EditorSymbol.image("chevron.left.forwardslash.chevron.right", size: 11), forSegment: 0)
        viewMode.setAccessibilityIdentifier("document-view-mode")
        viewMode.setAccessibilityLabel(L10n.text(.documentView))
        viewMode.target = target
        viewMode.action = #selector(EditorApplication.changeViewMode(_:))
        viewMode.isHidden = true
        mode.view = viewMode
        mode.label = L10n.text(.documentView)
        mode.visibilityPriority = .high
        mode.autovalidates = false
    }

    func install(in window: NSWindow) {
        guard window.toolbar !== bar else { return }
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.titlebarSeparatorStyle = .none
        window.toolbar = bar
    }

    func update(for session: EditorSession) {
        let available = session.presentation?.supportsStructure == true
        reload.isEnabled = session.documentURL != nil && session.reloadRequest == nil && session.saveRequest == nil
        save.isEnabled = !session.isReadOnly && session.saveRequest?.isCancelling != true
        find.isEnabled = !session.isReadOnly || session.presentation?.findTarget(for: .showFindInterface) != nil
        viewMode.isHidden = !available
        if available, let presentation = session.presentation {
            if viewMode.label(forSegment: 1) != presentation.structureTitle {
                viewMode.setLabel(presentation.structureTitle, forSegment: 1)
                viewMode.setImage(EditorSymbol.image(presentation.kind == .csv ? "tablecells" : "list.bullet.indent",
                                                     size: 11), forSegment: 1)
                viewMode.sizeToFit()
            }
            viewMode.selectedSegment = presentation.showsStructure ? 1 : 0
        }
        let index = bar.items.firstIndex { $0.itemIdentifier == Item.mode }
        if available, index == nil, let position = bar.items.firstIndex(of: find) {
            bar.insertItem(withItemIdentifier: Item.mode, at: position)
        } else if !available, let index {
            bar.removeItem(at: index)
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.name, .flexibleSpace, Item.open, Item.find, Item.reload, Item.save]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [Item.mode]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        [name, open, mode, find, reload, save].first { $0.itemIdentifier == identifier }
    }
}
