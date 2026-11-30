//
//  Parser.swift
//  passKit
//
//  Created by Danny Moesch on 16.08.18.
//  Copyright © 2018 Bob Sun. All rights reserved.
//

class Parser {
    let firstLine: String
    let additionsSection: String
    let purgedAdditionalLines: [String]

    // The parsing process is expensive. This field makes sure it is only done once if actually needed.
    private(set) lazy var additionFields = getAdditionFields()

    init(plainText: String) {
        let splittedPlainText = plainText.splitByNewline()

        self.firstLine = splittedPlainText.first!
        self.additionsSection = splittedPlainText[1...].joined(separator: "\n")
        self.purgedAdditionalLines = splittedPlainText[1...].filter { !$0.isEmpty }
    }

    private func getAdditionFields() -> [AdditionField] {
        var unknownIndex: UInt = 0
        return Self.attributes(in: additionsSection).map { key, value in
            if let key {
                return key => value
            }
            unknownIndex += 1
            return Constants.unknown(unknownIndex) => value
        }
    }

    /// The "key: value" lines of the additions. A value continues on the indented lines that follow it,
    /// which is also how Pass Picker stores multi-line values and lists:
    ///
    ///     notes:
    ///       first line
    ///       second line
    ///     tags:
    ///       - one
    ///       - two
    ///
    /// "key: |" keeps the indented lines' line breaks too, and "key: >" joins them with spaces. Unindented
    /// "- item" lines under a bare "key:" are a list as well. Lines without a key have a `nil` key.
    static func attributes(in additions: String) -> [(key: String?, value: String)] {
        let lines = additions.splitByNewline()
        var attributes = [(key: String?, value: String)]()
        var lineNumber = 0
        while lineNumber < lines.count {
            let line = lines[lineNumber]
            lineNumber += 1
            let trimmedLine = line.trimmed
            guard !trimmedLine.isEmpty else {
                continue
            }
            var (key, value) = getKeyValuePair(from: line)
            // A bare "key:" heads a list or a multi-line value.
            if key == nil, trimmedLine.count > 1, trimmedLine.hasSuffix(":"), !trimmedLine.contains(": ") {
                key = String(trimmedLine.dropLast()).trimmed
                value = ""
            }
            guard let key else {
                attributes.append((nil, value))
                continue
            }
            var block = gatherIndentedLines(in: lines, startingAt: &lineNumber)
            if block == nil, value.isEmpty {
                block = gatherBulletLines(in: lines, startingAt: &lineNumber)
            }
            switch value {
            case Constants.MULTILINE_WITH_LINE_BREAK_INDICATOR:
                value = (block ?? []).joined(separator: Constants.MULTILINE_WITH_LINE_BREAK_SEPARATOR).trimmed
            case Constants.MULTILINE_WITHOUT_LINE_BREAK_INDICATOR:
                value = (block ?? []).joined(separator: Constants.MULTILINE_WITHOUT_LINE_BREAK_SEPARATOR).trimmed
            default:
                if let block {
                    value = ([value].filter { !$0.isEmpty } + block).joined(separator: "\n").trimmed
                }
            }
            attributes.append((key, value))
        }
        return attributes
    }

    /// The lines indented at least as far as the first one, dedented by that much. Blank lines between
    /// them are kept.
    private static func gatherIndentedLines(in lines: [String], startingAt lineNumber: inout Int) -> [String]? {
        guard let first = lines[lineNumber...].first(where: { !$0.trimmed.isEmpty }) else {
            return nil
        }
        let indent = first.prefix { $0 == Character(Constants.BLANK) }.count
        guard indent > 0 else {
            return nil
        }
        let initialBlanks = String(repeating: Constants.BLANK, count: indent)
        var block = [String]()
        var keptCount = 0
        var index = lineNumber
        while index < lines.count {
            let line = lines[index]
            if line.trimmed.isEmpty {
                block.append("")
            } else if line.starts(with: initialBlanks) {
                block.append(String(line.dropFirst(indent)))
                // Trailing blank lines are left out.
                keptCount = block.count
                lineNumber = index + 1
            } else {
                break
            }
            index += 1
        }
        return Array(block.prefix(keptCount))
    }

    /// Unindented "- item" lines, as lists were written before they were indented.
    private static func gatherBulletLines(in lines: [String], startingAt lineNumber: inout Int) -> [String]? {
        var block = [String]()
        var index = lineNumber
        while index < lines.count {
            let line = lines[index].trimmed
            if line.isEmpty {
                index += 1
                continue
            }
            guard Attribute.isListItem(line) else {
                break
            }
            block.append(line)
            index += 1
            lineNumber = index
        }
        return block.isEmpty ? nil : block
    }

    /// Split line from password file in to a key-value pair separted by `: `.
    ///
    /// - Parameter line: Line from a password file
    /// - Returns: Pair of two `String`s of which the first one can be 'nil'
    static func getKeyValuePair(from line: String) -> (key: String?, value: String) {
        // Only the first ": " separates the key; the value may contain more.
        var items = [line]
        if let separator = line.range(of: ": ") {
            items = [line[..<separator.lowerBound], line[separator.upperBound...]].map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        var key: String?
        var value = ""
        if items.count == 1 || (items[0].isEmpty && items[1].isEmpty) {
            // No ': ' found, or empty on both sides of ': '.
            value = line
            // "otpauth" special case
            if value.hasPrefix(Constants.OTPAUTH_URL_START) {
                key = Constants.OTPAUTH
            }
        } else {
            if !items[0].isEmpty {
                key = items[0]
            }
            value = items[1]
        }
        return (key, value)
    }
}
