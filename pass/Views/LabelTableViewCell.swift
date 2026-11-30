//
//  LabelTableViewCell.swift
//  pass
//
//  Created by Mingshen Sun on 2/2/2017.
//  Copyright © 2017 Bob Sun. All rights reserved.
//

import passKit
import SVProgressHUD
import UIKit

struct LabelTableViewCellData {
    var title: String
    var content: String
}

class LabelTableViewCell: UITableViewCell {
    @IBOutlet var contentLabel: UILabel!
    @IBOutlet var titleLabel: UILabel!

    private enum CellType {
        case password, secret, URL, HOTP, other
    }

    private var type = CellType.other
    /// Whether a secret field shows its value. The table keeps it, so set it before `cellData`.
    var isReveal = false
    /// A field whose key ends in "!": masked like the password. Set it before `cellData`.
    var isSecretField = false
    /// Called when the field is revealed or concealed.
    var onRevealChange: ((Bool) -> Void)?
    /// Called when an item of a list value is tapped.
    var onItemTap: ((Int) -> Void)?

    /// The highlighted item of a list value, while the field has keyboard focus.
    var selectedItem: Int? {
        didSet {
            updateItemHighlights()
        }
    }

    weak var delegatePasswordTableView: PasswordDetailTableViewController?

    private var passwordDisplayButton: UIButton?

    // Pass Picker field block: a rule above, the label, then the value in a dark rounded pill.
    private let ruleView = UIView()
    private let datumView = UIView()
    private let buttonStack = UIStackView()
    // The value: the content label, or a list's items.
    private let valueStack = UIStackView()
    private var itemHighlights = [UIView]()
    private var ruleHeightConstraint: NSLayoutConstraint!

    var showsRuleAbove = true {
        didSet {
            ruleHeightConstraint.constant = showsRuleAbove ? 6 : 0
        }
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        backgroundColor = Theme.Palette.surface
        titleLabel.font = Theme.mono(14, relativeTo: .subheadline)
        titleLabel.textColor = Theme.Palette.fieldLabel
        titleLabel.adjustsFontForContentSizeCategory = true
        contentLabel.textColor = Theme.Palette.datumText
        contentLabel.adjustsFontForContentSizeCategory = true

        ruleView.backgroundColor = Theme.Palette.fieldRule
        datumView.backgroundColor = Theme.Palette.datumBackground
        let focusBackground = UIView()
        focusBackground.backgroundColor = Theme.Palette.fieldRule
        selectedBackgroundView = focusBackground
        datumView.layer.cornerRadius = 12
        buttonStack.axis = .horizontal
        buttonStack.spacing = 4
        // A list's items sit 4pt apart.
        valueStack.axis = .vertical
        valueStack.spacing = 4

        // Replace the nib layout with the field block layout, keeping UIKit's margin guide constraints.
        let nibLabels: [UIView] = [titleLabel, contentLabel]
        NSLayoutConstraint.deactivate(contentView.constraints.filter { constraint in
            nibLabels.contains { $0 === constraint.firstItem || $0 === constraint.secondItem }
        })
        contentLabel.removeFromSuperview()
        for view in [ruleView, datumView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        for view in [valueStack, buttonStack] {
            view.translatesAutoresizingMaskIntoConstraints = false
            datumView.addSubview(view)
        }
        valueStack.addArrangedSubview(contentLabel)
        valueStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        valueStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        buttonStack.setContentHuggingPriority(.required, for: .horizontal)
        buttonStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let margins = contentView.layoutMarginsGuide
        ruleHeightConstraint = ruleView.heightAnchor.constraint(equalToConstant: 6)
        NSLayoutConstraint.activate([
            ruleView.topAnchor.constraint(equalTo: contentView.topAnchor),
            ruleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            ruleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ruleHeightConstraint,

            titleLabel.topAnchor.constraint(equalTo: ruleView.bottomAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor),

            datumView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10),
            datumView.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            datumView.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            datumView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),

            valueStack.topAnchor.constraint(equalTo: datumView.topAnchor, constant: 12),
            valueStack.bottomAnchor.constraint(equalTo: datumView.bottomAnchor, constant: -12),
            valueStack.leadingAnchor.constraint(equalTo: datumView.leadingAnchor, constant: 16),
            valueStack.trailingAnchor.constraint(equalTo: buttonStack.leadingAnchor, constant: -8),
            valueStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 21),

            buttonStack.trailingAnchor.constraint(equalTo: datumView.trailingAnchor, constant: -10),
            buttonStack.centerYAnchor.constraint(equalTo: datumView.centerYAnchor),
        ])
    }

    var cellData: LabelTableViewCellData? {
        didSet {
            guard let title = cellData?.title else {
                type = .other
                return
            }
            titleLabel.text = title
            if title.caseInsensitiveCompare("password") == .orderedSame {
                type = .password
            } else if title.caseInsensitiveCompare("HmacBased".localize()) == .orderedSame {
                type = .HOTP
            } else if isSecretField {
                type = .secret
            } else if title.lowercased().contains("url") {
                type = .URL
            } else {
                type = .other
            }
            showContent()
            updateButtons()
        }
    }

    /// The items of a list value the user can see.
    var visibleItems: [String]? {
        guard let content = cellData?.content, !isSecret || isReveal else {
            return nil
        }
        return Attribute.listItems(content)
    }

    private func showContent() {
        let content = cellData?.content ?? ""
        contentLabel.font = Theme.mono(17)
        contentLabel.textColor = Theme.Palette.datumText
        valueStack.arrangedSubviews.filter { $0 !== contentLabel }.forEach { $0.removeFromSuperview() }
        itemHighlights = []
        contentLabel.isHidden = false
        if isSecret, !isReveal {
            if type == .HOTP {
                contentLabel.text = Globals.oneTimePasswordDots
            } else {
                contentLabel.text = content.isEmpty ? "" : Globals.passwordDots
            }
        } else if let items = visibleItems {
            contentLabel.isHidden = true
            for (index, item) in items.enumerated() {
                valueStack.addArrangedSubview(makeItemRow(item, index: index))
            }
            updateItemHighlights()
        } else if type == .password || type == .secret {
            contentLabel.attributedText = Theme.attributedPassword(content, textColor: Theme.Palette.datumText, font: contentLabel.font)
        } else {
            contentLabel.text = content
        }
        passwordDisplayButton?.setTitle(isReveal ? "◉" : "◎", for: .normal)
    }

    // A bullet, then the item; the selected one is highlighted a little past its text, as in Pass Picker.
    private func makeItemRow(_ item: String, index: Int) -> UIView {
        let bullet = UILabel()
        bullet.text = "•"
        bullet.font = contentLabel.font
        bullet.textColor = Theme.Palette.datumText.withAlphaComponent(0.5)
        bullet.setContentHuggingPriority(.required, for: .horizontal)
        bullet.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = UILabel()
        label.text = item
        label.font = contentLabel.font
        label.textColor = Theme.Palette.datumText
        label.numberOfLines = 0
        let line = UIStackView(arrangedSubviews: [bullet, label])
        line.spacing = 8
        line.alignment = .firstBaseline

        let highlight = UIView()
        highlight.layer.cornerRadius = 4
        highlight.isUserInteractionEnabled = false
        itemHighlights.append(highlight)

        let row = UIView()
        for view in [highlight, line] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: row.topAnchor),
            line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            highlight.topAnchor.constraint(equalTo: row.topAnchor),
            highlight.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            highlight.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: -8),
            highlight.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: 8),
        ])
        row.tag = index
        row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapItem)))
        return row
    }

    @objc
    private func tapItem(_ recognizer: UITapGestureRecognizer) {
        if let index = recognizer.view?.tag {
            onItemTap?(index)
        }
    }

    private func updateItemHighlights() {
        for (index, highlight) in itemHighlights.enumerated() {
            highlight.backgroundColor = index == selectedItem ? Theme.Palette.datumText.withAlphaComponent(0.15) : .clear
        }
    }

    var isSecret: Bool {
        type == .password || type == .secret || type == .HOTP
    }

    // UIKit clears subview backgrounds on selection; keep the rule and pill visible when a field is keyboard-focused.
    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        restoreFieldColors()
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        restoreFieldColors()
    }

    private func restoreFieldColors() {
        ruleView.backgroundColor = Theme.Palette.fieldRule
        datumView.backgroundColor = Theme.Palette.datumBackground
        updateItemHighlights()
    }

    /// The long-press menu for this field.
    var menuActions: [UIAction] {
        var actions = [
            UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                SecurePasteboard.shared.copy(textToCopy: self?.cellData?.content)
            },
        ]
        if isSecret {
            actions.append(isReveal
                ? UIAction(title: "Conceal".localize(), image: UIImage(systemName: "eye.slash")) { [weak self] _ in self?.concealPassword(nil) }
                : UIAction(title: "Reveal".localize(), image: UIImage(systemName: "eye")) { [weak self] _ in self?.revealPassword(nil) })
        }
        if type == .HOTP {
            actions.append(UIAction(title: "NextPassword".localize(), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                self?.getNextHOTP(nil)
            })
        }
        if type == .URL {
            actions.append(UIAction(title: "CopyAndOpen".localize(), image: UIImage(systemName: "safari")) { [weak self] _ in
                self?.openLink(nil)
            })
        }
        return actions
    }

    @objc
    func revealPassword(_: Any?) {
        isReveal = true
        showContent()
        onRevealChange?(true)
    }

    @objc
    func concealPassword(_: Any?) {
        isReveal = false
        showContent()
        onRevealChange?(false)
    }

    @objc
    func reversePasswordDisplay(_ sender: Any?) {
        if isReveal {
            // conceal
            concealPassword(sender)
        } else {
            // reveal
            revealPassword(sender)
        }
    }

    @objc
    func openLink(_: Any?) {
        // if isURLCell, passwordTableView should not be nil
        delegatePasswordTableView!.openLink(to: cellData?.content)
    }

    @objc
    func getNextHOTP(_: Any?) {
        // if isHOTPCell, passwordTableView should not be nil
        delegatePasswordTableView!.getNextHOTP()
    }

    private func makeGlyphButton(_ glyph: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(glyph, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.tintColor = Theme.Palette.datumText.withAlphaComponent(0.7)
        button.addTarget(self, action: action, for: .touchUpInside)
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return button
    }

    private func updateButtons() {
        buttonStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        passwordDisplayButton = nil

        switch type {
        case .password, .secret:
            if let content = cellData?.content, !content.isEmpty {
                passwordDisplayButton = makeGlyphButton(isReveal ? "◉" : "◎", action: #selector(reversePasswordDisplay))
            }
        case .HOTP:
            buttonStack.addArrangedSubview(makeGlyphButton("↻", action: #selector(getNextHOTP)))
            passwordDisplayButton = makeGlyphButton(isReveal ? "◉" : "◎", action: #selector(reversePasswordDisplay))
        default:
            break
        }
        if let passwordDisplayButton {
            buttonStack.addArrangedSubview(passwordDisplayButton)
        }
    }
}
