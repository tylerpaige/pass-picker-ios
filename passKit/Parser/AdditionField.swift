//
//  AdditionField.swift
//  passKit
//
//  Created by Danny Moesch on 30.09.18.
//  Copyright © 2018 Bob Sun. All rights reserved.
//

public struct AdditionField: Hashable {
    public let title: String, content: String

    public init(title: String = "", content: String = "") {
        self.title = title
        self.content = content
    }

    var asString: String {
        title.isEmpty ? content : title + ": " + content
    }

    var asTuple: (String, String) {
        (title, content)
    }
}

extension AdditionField {
    static func | (left: String, right: AdditionField) -> String {
        left | right.asString
    }

    static func | (left: AdditionField, right: String) -> String {
        left.asString | right
    }

    static func | (left: AdditionField, right: AdditionField) -> String {
        left.asString | right
    }
}

infix operator =>: MultiplicationPrecedence

public extension String {
    static func => (key: String, value: String) -> AdditionField {
        AdditionField(title: key, content: value)
    }
}

/// One "key: value" line of the additions, as Pass Picker edits them. A line without a key has an empty `key`.
public struct Attribute: Equatable {
    public var key: String
    public var value: String

    public init(key: String = "", value: String = "") {
        self.key = key
        self.value = value
    }

    public var isEmpty: Bool {
        key.isEmpty && value.isEmpty
    }

    /// The attributes of the lines after the password. Multi-line values and lists are one attribute each.
    public static func parse(_ additions: String) -> [Self] {
        Parser.attributes(in: additions).map { key, value in
            // An otpauth:// URI stays a line of its own.
            guard let key, !(key == Constants.OTPAUTH && value.hasPrefix(Constants.OTPAUTH_URL_START)) else {
                return Self(value: value)
            }
            return Self(key: key, value: value)
        }
    }

    /// Lines for `parse`: "key: value", or "key:" followed by the value's lines indented by two spaces.
    public static func serialize(_ attributes: [Self]) -> String {
        attributes
            .map { attribute in
                let key = attribute.key.trimmed
                let value = attribute.value.replacingOccurrences(of: "^\\n+", with: "", options: .regularExpression).trimmingTrailingWhitespace
                if !value.contains("\n") {
                    if key.isEmpty {
                        return value.trimmed
                    }
                    return value.isEmpty ? "\(key):" : "\(key): \(value.trimmed)"
                }
                if key.isEmpty {
                    return value
                }
                return (["\(key):"] + value.components(separatedBy: "\n").map { $0.isEmpty ? "" : "  \($0)" }).joined(separator: "\n")
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// A "- " or "* " bullet line.
    public static func isListItem(_ line: String) -> Bool {
        line.range(of: "^[-*](\\s|$)", options: .regularExpression) != nil
    }

    /// The items of a value whose every line is a bullet; `nil` for any other value.
    public static func listItems(_ value: String) -> [String]? {
        let lines = value.components(separatedBy: "\n")
        guard lines.allSatisfy(isListItem) else {
            return nil
        }
        return lines.map { String($0.dropFirst()).trimmed }
    }

    /// A key ending in "!" (e.g. "pin!: 1234") marks a secret: masked like the password.
    public static func isSecretKey(_ key: String) -> Bool {
        let key = key.trimmed
        return key.count > 1 && key.hasSuffix("!")
    }

    /// The key as shown, without a secret's "!".
    public static func displayKey(_ key: String) -> String {
        isSecretKey(key) ? String(key.trimmed.dropLast()).trimmingTrailingWhitespace : key
    }
}

private extension String {
    var trimmingTrailingWhitespace: String {
        replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
    }
}
