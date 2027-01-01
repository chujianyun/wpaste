import AppKit
import SwiftUI

struct HistoryOverlayView: View {
    @Bindable var history: HistoryStore
    @Bindable var pinboards: PinboardStore
    var linkPreviewsEnabled = true
    var linkPreviewService: LinkPreviewService? = nil
    var shortcutBindings: [ShortcutAction: Shortcut] = ShortcutManager.defaultShortcuts
    let onPaste: (ClipboardItem, Bool) -> Void
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    var onCopyOnly: ((ClipboardItem) -> Void)? = nil
    var onOpenFeedback: () -> Void = {}
    var onModalPresentationChange: (Bool) -> Void = { _ in }

    @State private var navigation = OverlayNavigation(itemCount: 0)
    @State private var selectedPinboardID: UUID?
    @State private var plainTextModeActive = false
    @State private var showingNewPinboard = false
    @State private var newPinboardName = ""
    @State private var boardBeingRenamed: Pinboard?
    @State private var renamedBoardName = ""
    @State private var toastMessage: String?
    @State private var toastDismissal: Task<Void, Never>?
    @FocusState private var searchFocused: Bool

    private var keyRouter: OverlayKeyRouter {
        OverlayKeyRouter(shortcuts: shortcutBindings)
    }

    private var isShowingModalAlert: Bool {
        showingNewPinboard || boardBeingRenamed != nil
    }

    var body: some View {
        VStack(spacing: 10) {
            navigationBar
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 18) {
                        ForEach(Array(displayedItems.enumerated()), id: \.element.id) { index, item in
                            ClipboardCardView(
                                item: item,
                                index: index,
                                isSelected: navigation.selectedIndex == index,
                                linkPreviewsEnabled: linkPreviewsEnabled,
                                linkPreviewService: linkPreviewService
                            )
                                .id(item.id)
                                .onTapGesture { selectAndPaste(index: index, item: item) }
                                .contextMenu { contextMenu(for: item) }
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
                .onChange(of: navigation.selectedIndex) { _, index in
                    guard let index, displayedItems.indices.contains(index) else { return }
                    withAnimation { proxy.scrollTo(displayedItems[index].id, anchor: .center) }
                }
            }
        }
        .padding(.vertical, 12)
        .frame(minWidth: 760, minHeight: 300)
        .background(.ultraThinMaterial)
        .background(OverlayKeyMonitor(handler: handleKeyEvent))
        .onAppear { reloadHistory(); syncCount() }
        .onChange(of: history.query) { _, _ in syncCount() }
        .onChange(of: history.selectedType) { _, _ in syncCount() }
        .onChange(of: selectedPinboardID) { _, _ in
            syncCount()
            verifySelectedPinboard()
        }
        .onChange(of: isShowingModalAlert) { _, presented in
            onModalPresentationChange(presented)
        }
        .onDisappear {
            if isShowingModalAlert { onModalPresentationChange(false) }
        }
        .alert("新建 Pinboard", isPresented: $showingNewPinboard) {
            TextField("名称", text: $newPinboardName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                createPinboard()
            }
            .disabled(trimmed(newPinboardName).isEmpty)
        }
        .alert("重命名 Pinboard", isPresented: Binding(
            get: { boardBeingRenamed != nil },
            set: { if !$0 { boardBeingRenamed = nil } }
        )) {
            TextField("名称", text: $renamedBoardName)
            Button("取消", role: .cancel) { boardBeingRenamed = nil }
            Button("保存") {
                renameSelectedPinboard()
            }
            .disabled(trimmed(renamedBoardName).isEmpty)
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 18)
                    .transition(.opacity)
                    .accessibilityIdentifier("overlay-toast")
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toastMessage)
    }

    private var navigationBar: some View {
        HStack(spacing: 14) {
            HistorySearchField(text: $history.query, selectedType: $history.selectedType)
                .focused($searchFocused)
                .frame(width: 300, height: 26)
            boardButton(title: "剪贴板历史", id: nil)
            ForEach(pinboards.pinboards) { board in boardButton(title: board.name, id: board.id) }
            Button {
                onModalPresentationChange(true)
                showingNewPinboard = true
            } label: { Image(systemName: "plus") }
                .buttonStyle(.plain)
            if plainTextModeActive {
                Text("纯文本")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                    .accessibilityIdentifier("plain-text-mode-indicator")
            }
            Spacer()
            Button {
                onOpenFeedback()
            } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("问题反馈")
            OverlaySettingsButton(action: onOpenSettings)
                .frame(width: 28, height: 28)
        }
        .padding(.horizontal, 24)
    }

    private func boardButton(title: String, id: UUID?) -> some View {
        Button(title) { selectedPinboardID = id }
            .buttonStyle(.plain)
            .fontWeight(selectedPinboardID == id ? .semibold : .regular)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selectedPinboardID == id ? Color.primary.opacity(0.1) : .clear, in: Capsule())
            .contextMenu {
                if let id, let index = pinboards.pinboards.firstIndex(where: { $0.id == id }) {
                    Button("重命名") {
                        onModalPresentationChange(true)
                        renamedBoardName = title
                        boardBeingRenamed = pinboards.pinboards[index]
                    }
                    Button("向左移动") {
                        do { try pinboards.move(id: id, to: max(0, index - 1)) } catch {
                            showToast("移动失败：\(error.localizedDescription)")
                        }
                    }
                    .disabled(index == 0)
                    Button("向右移动") {
                        do { try pinboards.move(id: id, to: min(pinboards.pinboards.count - 1, index + 1)) } catch {
                            showToast("移动失败：\(error.localizedDescription)")
                        }
                    }
                    .disabled(index == pinboards.pinboards.count - 1)
                    Divider()
                    Button("删除 Pinboard", role: .destructive) {
                        do {
                            try pinboards.delete(id: id)
                            selectedPinboardID = nil
                        } catch {
                            showToast("删除失败：\(error.localizedDescription)")
                        }
                    }
                }
            }
    }

    @ViewBuilder
    private func contextMenu(for item: ClipboardItem) -> some View {
        let unavailable = item.payload.unavailableReason()
        Button("复制") { copyItem(item) }
            .disabled(unavailable != nil)
        Button("纯文本粘贴") { pasteItem(item, plainText: true) }
            .disabled(unavailable != nil)
        if let unavailable {
            Text(unavailable)
        }
        if !pinboards.pinboards.isEmpty {
            Menu("收藏到 Pinboard") {
                ForEach(pinboards.pinboards) { board in
                    Button(board.name) { collect(item, to: board) }
                }
            }
        }
        Divider()
        Button("删除", role: .destructive) { deleteItem(item) }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Let an active IME composition consume Return/arrows/Escape; a
        // committed search field still routes those keys to the panel.
        if let textView = event.window?.firstResponder as? NSTextView,
           textView.hasMarkedText(),
           !event.modifierFlags.contains(.command) {
            return false
        }
        let command = keyRouter.command(
            forKeyCode: UInt32(event.keyCode),
            modifiers: ShortcutModifiers(event.modifierFlags)
        )
        guard let command else { return false }
        if event.isARepeat, command == .close || command == .togglePlainText {
            return true
        }
        execute(command)
        return true
    }

    private func execute(_ command: OverlayKeyCommand) {
        switch command {
        case .movePrevious:
            navigation.movePrevious()
        case .moveNext:
            navigation.moveNext()
        case .paste:
            pasteSelection(plainText: false)
        case .close:
            onClose()
        case .togglePlainText:
            plainTextModeActive.toggle()
            showToast(plainTextModeActive ? "纯文本模式已开启" : "纯文本模式已关闭")
        case let .quickPaste(position):
            guard let index = navigation.selectQuickPosition(position),
                  displayedItems.indices.contains(index) else { return }
            pasteItem(displayedItems[index], plainText: false)
        case .nextPinboard:
            cyclePinboard(forward: true)
        case .previousPinboard:
            cyclePinboard(forward: false)
        }
    }

    private func cyclePinboard(forward: Bool) {
        let boards = pinboards.pinboards
        guard !boards.isEmpty else {
            showToast("还没有 Pinboard")
            return
        }
        let identifiers: [UUID?] = [nil] + boards.map(\.id)
        let currentIndex = identifiers.firstIndex(of: selectedPinboardID) ?? 0
        let delta = forward ? 1 : -1
        let nextIndex = (currentIndex + delta + identifiers.count) % identifiers.count
        selectedPinboardID = identifiers[nextIndex]
        let name = nextIndex == 0 ? "剪贴板历史" : boards[nextIndex - 1].name
        syncCount()
        showToast(name)
    }

    private func selectAndPaste(index: Int, item: ClipboardItem) {
        navigation.select(index)
        pasteItem(item, plainText: false)
    }

    private func copyItem(_ item: ClipboardItem) {
        if let reason = item.payload.unavailableReason() {
            showToast(reason)
            return
        }
        if let onCopyOnly {
            onCopyOnly(item)
        } else {
            onPaste(item, false)
        }
    }

    private func pasteItem(_ item: ClipboardItem, plainText: Bool) {
        if let reason = item.payload.unavailableReason() {
            showToast(reason)
            return
        }
        onPaste(item, plainText || plainTextModeActive)
    }

    private func deleteItem(_ item: ClipboardItem) {
        do {
            try history.delete(id: item.id)
            syncCount()
        } catch {
            showToast("删除失败：\(error.localizedDescription)")
        }
    }

    private func reloadHistory() {
        do {
            try history.reload()
        } catch {
            showToast("读取历史失败：\(error.localizedDescription)")
        }
    }

    private func verifySelectedPinboard() {
        guard let selectedPinboardID else { return }
        do {
            _ = try pinboards.itemIDs(in: selectedPinboardID)
        } catch {
            showToast("读取 Pinboard 失败：\(error.localizedDescription)")
        }
    }

    private func createPinboard() {
        let name = trimmed(newPinboardName)
        guard !name.isEmpty else { return }
        do {
            _ = try pinboards.create(name: name)
            newPinboardName = ""
        } catch {
            showToast("创建失败：\(error.localizedDescription)")
        }
    }

    private func renameSelectedPinboard() {
        guard let board = boardBeingRenamed else { return }
        let name = trimmed(renamedBoardName)
        guard !name.isEmpty else { return }
        do {
            try pinboards.rename(id: board.id, name: name)
        } catch {
            showToast("重命名失败：\(error.localizedDescription)")
        }
        boardBeingRenamed = nil
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collect(_ item: ClipboardItem, to board: Pinboard) {
        do {
            try pinboards.add(itemID: item.id, to: board.id)
            showToast("已收藏到「\(board.name)」")
        } catch {
            showToast("收藏失败，请重试")
        }
    }

    private func showToast(_ message: String) {
        toastDismissal?.cancel()
        toastMessage = message
        toastDismissal = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    private var displayedItems: [ClipboardItem] {
        guard let selectedPinboardID else { return history.filteredItems }
        guard let ids = try? pinboards.itemIDs(in: selectedPinboardID) else { return [] }
        let set = Set(ids)
        return history.filteredItems.filter { set.contains($0.id) }
    }

    private func syncCount() {
        navigation.updateItemCount(displayedItems.count)
    }

    private func pasteSelection(plainText: Bool) {
        guard let index = navigation.selectedIndex, displayedItems.indices.contains(index) else { return }
        pasteItem(displayedItems[index], plainText: plainText)
    }
}

private struct OverlayKeyMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handler = handler
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handler = handler
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class MonitorView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                removeMonitor()
            } else {
                installMonitor()
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { removeMonitor() }
            super.viewWillMove(toWindow: newWindow)
        }

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self, let window = self.window, window.isVisible, window.isKeyWindow else {
                    return event
                }
                guard event.window == nil || event.window === window else { return event }
                return self.handler?(event) == true ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

    }
}

private struct OverlaySettingsButton: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "打开设置")!,
            target: context.coordinator,
            action: #selector(Coordinator.openSettings)
        )
        button.isBordered = false
        button.imageScaling = .scaleProportionallyDown
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        button.toolTip = "打开设置"
        button.setAccessibilityLabel("打开设置")
        button.setAccessibilityIdentifier("overlay-settings")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void

        init(action: @escaping () -> Void) { self.action = action }

        @objc func openSettings() { action() }
    }
}

private struct HistorySearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectedType: HistoryContentType

    func makeNSView(context: Context) -> TypeFilteringSearchField {
        let container = TypeFilteringSearchField()
        container.typeSelector.addItems(withTitles: HistoryContentType.allCases.map(\.rawValue))
        container.typeSelector.target = context.coordinator
        container.typeSelector.action = #selector(Coordinator.typeChanged(_:))
        let field = container.searchField
        field.placeholderString = "搜索"
        field.setAccessibilityLabel("搜索")
        container.clearButton.target = context.coordinator
        container.clearButton.action = #selector(Coordinator.clearSearch(_:))
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        return container
    }

    func updateNSView(_ container: TypeFilteringSearchField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.selectedType = $selectedType
        container.typeSelector.selectItem(withTitle: selectedType.rawValue)
        container.setQuery(text)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, selectedType: $selectedType) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        var selectedType: Binding<HistoryContentType>

        init(text: Binding<String>, selectedType: Binding<HistoryContentType>) {
            self.text = text
            self.selectedType = selectedType
        }

        @objc func typeChanged(_ selector: NSPopUpButton) {
            guard let title = selector.titleOfSelectedItem,
                  let type = HistoryContentType(rawValue: title) else { return }
            selectedType.wrappedValue = type
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            searchChanged(field)
        }

        @objc func searchChanged(_ field: NSTextField) {
            text.wrappedValue = field.stringValue
            (field.superview as? TypeFilteringSearchField)?.clearButton.isHidden = field.stringValue.isEmpty
        }

        @objc func clearSearch(_ button: NSButton) {
            guard let container = button.superview as? TypeFilteringSearchField else { return }
            container.setQuery("")
            text.wrappedValue = ""
            container.window?.makeFirstResponder(container.searchField)
        }
    }
}

// Separate native controls share one search outline so AppKit's placeholder and
// field editor never draw beneath the type selector.
private final class TypeFilteringSearchField: NSView {
    let typeSelector = NSPopUpButton(frame: .zero, pullsDown: false)
    let searchField = NSTextField(frame: .zero)
    let clearButton = NSButton(frame: .zero)
    private let searchIcon = NSImageView(frame: .zero)
    private let divider = NSBox(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        typeSelector.isBordered = false
        typeSelector.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        typeSelector.setAccessibilityLabel("筛选内容类型")
        typeSelector.setAccessibilityIdentifier("history-type-filter")
        typeSelector.toolTip = "按类型筛选"
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.setAccessibilityIdentifier("history-search-icon")
        searchIcon.setAccessibilityElement(false)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "清空搜索")
        clearButton.imagePosition = .imageOnly
        clearButton.isBordered = false
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.setAccessibilityLabel("清空搜索")
        clearButton.setAccessibilityIdentifier("history-search-clear")
        clearButton.toolTip = "清空搜索"
        clearButton.isHidden = true
        searchField.isBordered = false
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.usesSingleLineMode = true
        searchField.lineBreakMode = .byClipping
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        divider.boxType = .separator
        addSubview(typeSelector)
        addSubview(divider)
        addSubview(searchIcon)
        addSubview(searchField)
        addSubview(clearButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 300, height: 26) }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
    }

    func setQuery(_ query: String) {
        if searchField.stringValue != query { searchField.stringValue = query }
        if let editor = searchField.currentEditor(), editor.string != query { editor.string = query }
        clearButton.isHidden = query.isEmpty
    }

    override func layout() {
        super.layout()
        typeSelector.frame = NSRect(x: 5, y: 2, width: 66, height: max(0, bounds.height - 4))
        divider.frame = NSRect(x: 75, y: 5, width: 1, height: max(0, bounds.height - 10))
        let inputHeight = min(searchField.intrinsicContentSize.height, bounds.height - 4)
        searchIcon.frame = NSRect(x: 83, y: (bounds.height - 14) / 2, width: 14, height: 14)
        searchField.frame = NSRect(x: 103, y: (bounds.height - inputHeight) / 2,
                                  width: max(0, bounds.width - 134), height: inputHeight)
        clearButton.frame = NSRect(x: bounds.width - 25, y: (bounds.height - 20) / 2, width: 20, height: 20)
    }
}
