//
//  AttributesGridView.swift
//  pass
//
//  Pass Picker's attribute editor: a key/value grid with a blank row at the end for adding more.
//  With a hardware keyboard it works like a spreadsheet: arrows and Tab move between cells, Return
//  edits one, typing replaces it. Values may span lines, and lines starting with "- " make a list.
//

import GameController
import passKit
import UIKit

final class AttributesGridView: UIView {
    enum Column: Int {
        case key, value
    }

    private struct Position: Equatable {
        var row: Int
        var column: Column
    }

    var attributes: [Attribute] {
        didSet {
            reloadRows()
        }
    }

    /// Called whenever a cell changes.
    var onChange: (([Attribute]) -> Void)?
    /// Called on ↑ from the first row.
    var onExitUp: (() -> Void)?
    /// Called when the grid's height may have changed.
    var onLayoutChange: (() -> Void)?

    private let mode: Theme.Mode
    private var active = Position(row: 0, column: .key)
    /// The selected line within a list value.
    private var activeItem = 0
    private var isEditing = false
    private var editOriginal = ""
    private var copiedItem: Int?
    /// Set while an editor is removed on purpose, so its end-of-editing callback leaves the grid alone.
    private var isSwitchingEditor = false

    private let gridView = UIView()
    private let rowsStack = UIStackView()
    private var rowViews = [RowView]()
    private let hintsStack = UIStackView()

    private var keyEditor: UITextField?
    private var valueEditor: UITextView?

    private static let font = Theme.mono(14)
    private static let lineHeight = font.pointSize * 24 / 14
    private static let rule = UIColor.white.withAlphaComponent(0.1)

    init(attributes: [Attribute], mode: Theme.Mode) {
        self.attributes = attributes
        self.mode = mode
        super.init(frame: .zero)

        gridView.backgroundColor = mode.input
        gridView.layer.cornerRadius = 6
        gridView.clipsToBounds = true
        rowsStack.axis = .vertical
        hintsStack.axis = .vertical
        hintsStack.spacing = 2

        let stack = UIStackView(arrangedSubviews: [gridView, hintsStack])
        stack.axis = .vertical
        stack.spacing = 8
        for view in [stack, rowsStack] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(stack)
        gridView.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowsStack.topAnchor.constraint(equalTo: gridView.topAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: gridView.bottomAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: gridView.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: gridView.trailingAnchor),
        ])

        reloadRows()
        updateHints()
        NotificationCenter.default.addObserver(self, selector: #selector(updateHints), name: .GCKeyboardDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateHints), name: .GCKeyboardDidDisconnect, object: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Model

    /// The attributes plus the blank row for adding one.
    private var rows: [Attribute] {
        attributes + [Attribute()]
    }

    private var hasHardwareKeyboard: Bool {
        GCKeyboard.coalesced != nil
    }

    private func cellValue(_ position: Position) -> String {
        let row = rows[position.row]
        return position.column == .key ? row.key : row.value
    }

    /// The lines of the active cell when it's a list value.
    private var activeItems: [String]? {
        active.column == .value ? Attribute.listItems(rows[active.row].value) : nil
    }

    private func commit(_ next: [Attribute]) {
        var next = next
        // Trailing empty rows collapse into the built-in blank row.
        while next.last?.isEmpty == true {
            next.removeLast()
        }
        attributes = next
        onChange?(next)
    }

    private func setCell(_ position: Position, _ text: String) {
        var next = attributes
        if position.row >= next.count {
            next.append(Attribute())
        }
        if position.column == .key {
            next[position.row].key = text.replacingOccurrences(of: ":", with: "")
        } else {
            next[position.row].value = text
        }
        commit(next)
    }

    private func deleteRow(_ row: Int) {
        guard row < attributes.count else {
            return
        }
        if isEditing {
            finishEditing()
        }
        var next = attributes
        next.remove(at: row)
        commit(next)
        moveTo(Position(row: min(row, attributes.count), column: active.column))
    }

    // MARK: - Moving

    private func moveTo(_ position: Position, item: Int = 0) {
        active = Position(row: min(max(position.row, 0), rows.count - 1), column: position.column)
        activeItem = item
        copiedItem = nil
        if !isEditing, !isFirstResponder {
            becomeFirstResponder()
        }
        updateFocus()
        scrollToActive()
    }

    /// The cell `offset` cells away in reading order, if any.
    private func step(_ offset: Int) -> Position? {
        let index = active.row * 2 + active.column.rawValue + offset
        guard index >= 0, index < rows.count * 2 else {
            return nil
        }
        return Position(row: index / 2, column: Column(rawValue: index % 2)!)
    }

    private func moveVertically(_ offset: Int) {
        // Step through list items before leaving the cell.
        if let items = activeItems, items.indices.contains(activeItem + offset) {
            moveTo(active, item: activeItem + offset)
            return
        }
        if offset < 0, active.row == 0 {
            onExitUp?()
            return
        }
        let next = Position(row: min(active.row + offset, rows.count - 1), column: active.column)
        // Entering a list from below lands on its last item.
        let nextItems = next.column == .value ? Attribute.listItems(rows[next.row].value) : nil
        moveTo(next, item: offset < 0 ? max((nextItems?.count ?? 1) - 1, 0) : 0)
    }

    /// Selects the first cell and takes the keyboard, e.g. when tabbing in from the password.
    func focusFirstCell() {
        moveTo(Position(row: 0, column: .key))
    }

    private func scrollToActive() {
        let cell = rowViews[active.row].cell(active.column)
        var view = superview
        while let candidate = view, !(candidate is UIScrollView) {
            view = candidate.superview
        }
        if let scrollView = view as? UIScrollView {
            scrollView.scrollRectToVisible(cell.convert(cell.bounds, to: scrollView).insetBy(dx: 0, dy: -8), animated: true)
        }
    }

    // MARK: - Editing

    private func startEditing(replacingWith initial: String? = nil) {
        editOriginal = cellValue(active)
        if let initial {
            setCell(active, initial)
        }
        isEditing = true
        copiedItem = nil
        let cell = rowViews[active.row].cell(active.column)
        let text = cellValue(active)
        isSwitchingEditor = true
        defer {
            isSwitchingEditor = false
        }
        if active.column == .key {
            let editor = keyEditor ?? makeKeyEditor()
            editor.text = text
            cell.showEditor(editor)
            editor.becomeFirstResponder()
            let end = editor.endOfDocument
            editor.selectedTextRange = editor.textRange(from: end, to: end)
        } else {
            let editor = valueEditor ?? makeValueEditor()
            editor.attributedText = Self.attributed(text, color: mode.text)
            editor.typingAttributes = Self.textAttributes(color: mode.text)
            cell.showEditor(editor)
            editor.becomeFirstResponder()
            editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        // Moving from one cell's editor to another's keeps the touch keyboard up.
        for other in rowViews.flatMap({ [$0.keyCell, $0.valueCell] }) where other !== cell {
            other.hideEditor()
        }
        updateFocus()
        onLayoutChange?()
        scrollToActive()
    }

    /// Leaves the cell being edited; with a hardware keyboard the grid keeps the keyboard to move on.
    private func finishEditing(keepingFocus: Bool = false) {
        guard isEditing else {
            return
        }
        isEditing = false
        isSwitchingEditor = true
        if keepingFocus {
            becomeFirstResponder()
        }
        for row in rowViews {
            row.keyCell.hideEditor()
            row.valueCell.hideEditor()
        }
        isSwitchingEditor = false
        reloadRows()
        onLayoutChange?()
    }

    private func cancelEditing() {
        setCell(active, editOriginal)
        finishEditing(keepingFocus: true)
    }

    /// Return or Tab: finish the cell and move to the next (or previous) one.
    private func finishEditingAndStep(_ offset: Int) {
        // On the touch keyboard there's no selecting a cell without editing it, so editing moves along.
        if !hasHardwareKeyboard, let next = step(offset) {
            moveTo(next)
            startEditing()
            return
        }
        finishEditing(keepingFocus: hasHardwareKeyboard)
        if let next = step(offset) {
            moveTo(next)
        }
    }

    private func makeKeyEditor() -> UITextField {
        let editor = UITextField()
        editor.font = Self.font
        editor.textColor = mode.text
        editor.tintColor = mode.text
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.spellCheckingType = .no
        editor.returnKeyType = .next
        editor.delegate = self
        editor.addTarget(self, action: #selector(keyEditorChanged), for: .editingChanged)
        keyEditor = editor
        return editor
    }

    private func makeValueEditor() -> UITextView {
        let editor = UITextView()
        editor.backgroundColor = .clear
        editor.isScrollEnabled = false
        editor.textContainerInset = .zero
        editor.textContainer.lineFragmentPadding = 0
        editor.tintColor = mode.text
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.spellCheckingType = .no
        editor.keyboardAppearance = .dark
        editor.delegate = self
        valueEditor = editor
        return editor
    }

    @objc
    private func keyEditorChanged(_ editor: UITextField) {
        let text = editor.text ?? ""
        // ":" ends the key and moves on to the value.
        if text.contains(":") {
            editor.text = text.replacingOccurrences(of: ":", with: "")
            setCell(active, editor.text ?? "")
            finishEditingAndStep(1)
            return
        }
        setCell(active, text)
    }

    /// A new line, continuing a "- " or "* " list. On an empty bullet, the bullet goes instead to end the list.
    private func insertNewline(in editor: UITextView) {
        let text = editor.text as NSString
        let selection = editor.selectedRange
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let line = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        let bullet = line.range(of: "^\\s*[-*] ", options: .regularExpression).map { String(line[$0]) } ?? ""
        let restOfLine = text.substring(from: NSMaxRange(selection)).components(separatedBy: "\n").first ?? ""
        let updated: String
        let caret: Int
        if !bullet.isEmpty, line == bullet, restOfLine.trimmed.isEmpty {
            updated = text.replacingCharacters(in: NSRange(location: lineStart, length: NSMaxRange(selection) - lineStart), with: "")
            caret = lineStart
        } else {
            let insert = "\n" + bullet
            updated = text.replacingCharacters(in: selection, with: insert)
            caret = selection.location + (insert as NSString).length
        }
        editor.attributedText = Self.attributed(updated, color: mode.text)
        editor.selectedRange = NSRange(location: caret, length: 0)
        setCell(active, updated)
        onLayoutChange?()
    }

    // MARK: - Copy and paste

    private func copyActive() {
        let text = activeItems.flatMap { $0.indices.contains(activeItem) ? $0[activeItem] : nil } ?? cellValue(active)
        guard !text.isEmpty else {
            return
        }
        // Keys ending in "!" are secrets, so clear them like the password.
        SecurePasteboard.shared.copy(textToCopy: text, expirationTime: Attribute.isSecretKey(rows[active.row].key) ? 45 : 0)
        let item = activeItem
        copiedItem = item
        updateFocus()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.copiedItem == item {
                self?.copiedItem = nil
                self?.updateFocus()
            }
        }
    }

    // Pasting replaces the cell's contents, like typing does.
    private func pasteIntoActive() {
        guard var text = UIPasteboard.general.string else {
            return
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Keys are a single line.
        if active.column == .key {
            text = text.replacingOccurrences(of: "\n+", with: " ", options: .regularExpression).trimmed
        }
        if !text.isEmpty {
            startEditing(replacingWith: text)
        }
    }

    // MARK: - Display

    static func textAttributes(color: UIColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        return [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .baselineOffset: (lineHeight - font.lineHeight) / 4,
        ]
    }

    static func attributed(_ text: String, color: UIColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: textAttributes(color: color))
    }

    private func reloadRows() {
        let rows = rows
        while rowViews.count < rows.count {
            let row = RowView(mode: mode)
            row.keyCell.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapCell)))
            row.valueCell.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapCell)))
            row.deleteButton.addTarget(self, action: #selector(tapDelete), for: .touchUpInside)
            rowViews.append(row)
            rowsStack.addArrangedSubview(row)
        }
        while rowViews.count > rows.count {
            rowViews.removeLast().removeFromSuperview()
        }
        for (index, row) in rowViews.enumerated() {
            row.show(rows[index], isFirst: index == 0, isTrailing: index == rows.count - 1)
        }
        if active.row >= rows.count {
            active.row = rows.count - 1
        }
        updateFocus()
        onLayoutChange?()
    }

    private func updateFocus() {
        let showsFocus = isFirstResponder
        for (index, row) in rowViews.enumerated() {
            for column in [Column.key, .value] {
                let isActive = index == active.row && column == active.column
                row.cell(column).showFocus(
                    isEditing: isActive && isEditing,
                    isFocused: isActive && showsFocus && !isEditing,
                    selectedItem: activeItem,
                    isCopied: copiedItem != nil
                )
            }
        }
    }

    @objc
    private func updateHints() {
        let hints = hasHardwareKeyboard
            ? [
                "enter to edit, enter again to finish (esc cancels)",
                "shift+enter for a new line",
                "start lines with - for a list",
                "cmd+c copies a cell or the selected list item, cmd+v pastes into a cell",
                "cmd+backspace deletes row",
            ]
            : [
                "tap a cell to edit",
                "start lines with - for a list",
                "× deletes a row",
            ]
        hintsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for hint in hints {
            let bullet = UILabel()
            bullet.text = "•"
            let label = UILabel()
            label.text = hint
            label.numberOfLines = 0
            for view in [bullet, label] {
                view.font = Theme.mono(12, relativeTo: .caption1)
                view.textColor = mode.label.withAlphaComponent(0.8)
            }
            bullet.widthAnchor.constraint(equalToConstant: 16).isActive = true
            let line = UIStackView(arrangedSubviews: [bullet, label])
            line.alignment = .firstBaseline
            hintsStack.addArrangedSubview(line)
        }
        onLayoutChange?()
    }

    private func position(of cell: UIView?) -> Position? {
        for (index, row) in rowViews.enumerated() {
            if cell === row.keyCell {
                return Position(row: index, column: .key)
            }
            if cell === row.valueCell {
                return Position(row: index, column: .value)
            }
        }
        return nil
    }

    @objc
    private func tapCell(_ recognizer: UITapGestureRecognizer) {
        guard let cell = recognizer.view as? CellView, let position = position(of: cell) else {
            return
        }
        let isActiveCell = position == active
        if isEditing, isActiveCell {
            return
        }
        let item = cell.item(at: recognizer.location(in: cell)) ?? 0
        // With a keyboard, a tap selects and a second one edits, like a click and a double-click;
        // on touch alone, a tap edits.
        if hasHardwareKeyboard {
            if isEditing {
                finishEditing(keepingFocus: true)
            } else if isActiveCell, isFirstResponder {
                startEditing()
                return
            }
            moveTo(position, item: item)
            return
        }
        moveTo(position, item: item)
        startEditing()
    }

    @objc
    private func tapDelete(_ sender: UIButton) {
        if let index = rowViews.firstIndex(where: { $0.deleteButton === sender }) {
            deleteRow(index)
        }
    }

    // MARK: - Hardware keyboard

    override var canBecomeFirstResponder: Bool {
        true
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        updateFocus()
        return didBecome
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        updateFocus()
        return didResign
    }

    override var keyCommands: [UIKeyCommand]? {
        if isEditing {
            var commands: [UIKeyCommand] = [
                .shortcut(UIKeyCommand.inputEscape, action: #selector(escapeEditing)),
                .shortcut("\r", action: #selector(returnEditing)),
                .shortcut("\t", action: #selector(tabForward)),
                .shortcut("\t", action: #selector(tabBackward), modifiers: .shift),
            ]
            if active.column == .value {
                commands.append(.shortcut("\r", action: #selector(newlineEditing), modifiers: .shift))
            }
            return commands
        }
        guard isFirstResponder else {
            return nil
        }
        return [
            .shortcut(UIKeyCommand.inputUpArrow, action: #selector(moveUp)),
            .shortcut(UIKeyCommand.inputDownArrow, action: #selector(moveDown)),
            .shortcut(UIKeyCommand.inputLeftArrow, action: #selector(moveLeft)),
            .shortcut(UIKeyCommand.inputRightArrow, action: #selector(moveRight)),
            .shortcut("\t", action: #selector(tabForward)),
            .shortcut("\t", action: #selector(tabBackward), modifiers: .shift),
            .shortcut("\r", action: #selector(returnSelected)),
        ]
    }

    @objc
    private func escapeEditing() {
        cancelEditing()
    }

    @objc
    private func returnEditing() {
        finishEditingAndStep(1)
    }

    @objc
    private func newlineEditing() {
        if let valueEditor {
            insertNewline(in: valueEditor)
        }
    }

    @objc
    private func tabForward() {
        if isEditing {
            finishEditingAndStep(1)
        } else if let next = step(1) {
            moveTo(next)
        }
    }

    @objc
    private func tabBackward() {
        if isEditing {
            finishEditingAndStep(-1)
        } else if let previous = step(-1) {
            moveTo(previous)
        }
    }

    @objc
    private func returnSelected() {
        startEditing()
    }

    @objc
    private func moveUp() {
        moveVertically(-1)
    }

    @objc
    private func moveDown() {
        moveVertically(1)
    }

    @objc
    private func moveLeft() {
        if active.column == .value {
            moveTo(Position(row: active.row, column: .key))
        }
    }

    @objc
    private func moveRight() {
        if active.column == .key {
            moveTo(Position(row: active.row, column: .value))
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if isFirstResponder, action == #selector(copy(_:)) || action == #selector(paste(_:)) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func copy(_: Any?) {
        copyActive()
    }

    override func paste(_: Any?) {
        pasteIntoActive()
    }

    // Backspace clears the cell and ⌘⌫ deletes the row; typing a character replaces the cell's contents,
    // like a spreadsheet.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isFirstResponder, !isEditing, let key = presses.first?.key else {
            super.pressesBegan(presses, with: event)
            return
        }
        let command = key.modifierFlags.contains(.command) || key.modifierFlags.contains(.control)
        switch key.keyCode {
        case .keyboardDeleteForward, .keyboardDeleteOrBackspace:
            if command {
                deleteRow(active.row)
            } else {
                setCell(active, "")
            }
            return
        default:
            break
        }
        let characters = key.characters
        if !command, characters.count == 1, let scalar = characters.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(scalar),
           // Arrows and other function keys come as private-use characters.
           !(0xF700 ... 0xF8FF).contains(scalar.value) {
            startEditing(replacingWith: characters)
            return
        }
        super.pressesBegan(presses, with: event)
    }
}

// MARK: - UITextFieldDelegate

extension AttributesGridView: UITextFieldDelegate {
    // The touch keyboard's Return moves on to the value.
    func textFieldShouldReturn(_: UITextField) -> Bool {
        finishEditingAndStep(1)
        return false
    }

    func textFieldDidEndEditing(_: UITextField) {
        if !isSwitchingEditor {
            finishEditing()
        }
    }
}

// MARK: - UITextViewDelegate

extension AttributesGridView: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        setCell(active, textView.text)
        onLayoutChange?()
    }

    // The touch keyboard's Return adds a line, continuing a list.
    func textView(_ textView: UITextView, shouldChangeTextIn _: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else {
            return true
        }
        insertNewline(in: textView)
        return false
    }

    func textViewDidEndEditing(_: UITextView) {
        if !isSwitchingEditor {
            finishEditing()
        }
    }
}

// MARK: - Rows and cells

private final class RowView: UIView {
    let keyCell: CellView
    let valueCell: CellView
    let deleteButton = UIButton(type: .system)
    private let topRule = UIView()

    init(mode: Theme.Mode) {
        self.keyCell = CellView(mode: mode, isValue: false)
        self.valueCell = CellView(mode: mode, isValue: true)
        super.init(frame: .zero)

        deleteButton.setTitle("×", for: .normal)
        deleteButton.titleLabel?.font = Theme.mono(14)
        deleteButton.tintColor = mode.text
        deleteButton.alpha = 0.5
        deleteButton.accessibilityLabel = "Delete attribute"
        topRule.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        let columnRule = UIView()
        columnRule.backgroundColor = topRule.backgroundColor

        for view in [keyCell, valueCell, topRule, columnRule, deleteButton] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            keyCell.topAnchor.constraint(equalTo: topAnchor),
            keyCell.bottomAnchor.constraint(equalTo: bottomAnchor),
            keyCell.leadingAnchor.constraint(equalTo: leadingAnchor),
            // Two fifths for the key, three for the value.
            keyCell.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.4),
            valueCell.topAnchor.constraint(equalTo: topAnchor),
            valueCell.bottomAnchor.constraint(equalTo: bottomAnchor),
            valueCell.leadingAnchor.constraint(equalTo: keyCell.trailingAnchor),
            valueCell.trailingAnchor.constraint(equalTo: trailingAnchor),

            topRule.topAnchor.constraint(equalTo: topAnchor),
            topRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            topRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            topRule.heightAnchor.constraint(equalToConstant: 1),
            columnRule.topAnchor.constraint(equalTo: topAnchor),
            columnRule.bottomAnchor.constraint(equalTo: bottomAnchor),
            columnRule.leadingAnchor.constraint(equalTo: valueCell.leadingAnchor),
            columnRule.widthAnchor.constraint(equalToConstant: 1),

            deleteButton.topAnchor.constraint(equalTo: topAnchor),
            deleteButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            deleteButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 32),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func cell(_ column: AttributesGridView.Column) -> CellView {
        column == .key ? keyCell : valueCell
    }

    func show(_ attribute: Attribute, isFirst: Bool, isTrailing: Bool) {
        topRule.isHidden = isFirst
        deleteButton.isHidden = isTrailing
        keyCell.show(attribute.key, placeholder: isTrailing ? "key" : nil)
        valueCell.show(attribute.value, placeholder: isTrailing ? "value" : nil)
        // Corner cells round with the grid so their focus outlines aren't clipped.
        var keyCorners = CACornerMask()
        var valueCorners = CACornerMask()
        if isFirst {
            keyCorners.insert(.layerMinXMinYCorner)
            valueCorners.insert(.layerMaxXMinYCorner)
        }
        if isTrailing {
            keyCorners.insert(.layerMinXMaxYCorner)
            valueCorners.insert(.layerMaxXMaxYCorner)
        }
        keyCell.layer.maskedCorners = keyCorners
        valueCell.layer.maskedCorners = valueCorners
    }
}

private final class CellView: UIView {
    private let mode: Theme.Mode
    private let isValue: Bool
    private let stack = UIStackView()
    private let displayStack = UIStackView()
    private var lineViews = [UILabel]()
    private var editor: UIView?

    init(mode: Theme.Mode, isValue: Bool) {
        self.mode = mode
        self.isValue = isValue
        super.init(frame: .zero)
        layer.cornerRadius = 6
        displayStack.axis = .vertical
        stack.axis = .vertical
        stack.addArrangedSubview(displayStack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            // The value leaves room for the delete button.
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: isValue ? -32 : -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ text: String, placeholder: String?) {
        let isList = isValue && Attribute.listItems(text) != nil
        // A list shows a line per item so the selected one can be highlighted.
        let lines = isList ? text.components(separatedBy: "\n") : [text]
        while lineViews.count < lines.count {
            let label = UILabel()
            label.numberOfLines = isValue ? 0 : 1
            label.layer.cornerRadius = 4
            label.clipsToBounds = true
            lineViews.append(label)
            displayStack.addArrangedSubview(label)
        }
        while lineViews.count > lines.count {
            lineViews.removeLast().removeFromSuperview()
        }
        for (label, line) in zip(lineViews, lines) {
            if text.isEmpty {
                // A blank row keeps its height; the trailing one says what goes where.
                label.attributedText = AttributesGridView.attributed(placeholder ?? " ", color: mode.text.withAlphaComponent(placeholder == nil ? 1 : 0.4))
            } else {
                label.attributedText = AttributesGridView.attributed(line, color: mode.text)
            }
            // Keys stay on one line.
            label.lineBreakMode = isValue ? .byWordWrapping : .byTruncatingTail
        }
    }

    /// The list line at `point`, if this cell shows a list.
    func item(at point: CGPoint) -> Int? {
        guard lineViews.count > 1 else {
            return nil
        }
        return lineViews.firstIndex { label in
            let frame = label.convert(label.bounds, to: self)
            return point.y >= frame.minY && point.y <= frame.maxY
        }
    }

    func showEditor(_ editor: UIView) {
        self.editor = editor
        displayStack.isHidden = true
        stack.addArrangedSubview(editor)
    }

    func hideEditor() {
        guard let editor else {
            return
        }
        // The same editor may have moved on to another cell.
        if editor.superview === stack {
            editor.removeFromSuperview()
        }
        self.editor = nil
        displayStack.isHidden = false
    }

    func showFocus(isEditing: Bool, isFocused: Bool, selectedItem: Int, isCopied: Bool) {
        let isList = lineViews.count > 1
        layer.borderWidth = isEditing || isFocused ? 1 : 0
        layer.borderColor = UIColor.white.withAlphaComponent(isEditing ? 0.6 : 0.3).cgColor
        if isEditing {
            backgroundColor = UIColor.black.withAlphaComponent(0.2)
        } else if isFocused, !isList {
            backgroundColor = UIColor.white.withAlphaComponent(isCopied ? 0.25 : 0.1)
        } else {
            backgroundColor = .clear
        }
        // List cells highlight the selected item instead.
        for (index, label) in lineViews.enumerated() {
            let isSelected = isList && isFocused && index == selectedItem
            label.backgroundColor = isSelected ? UIColor.white.withAlphaComponent(isCopied ? 0.25 : 0.1) : .clear
        }
    }
}
