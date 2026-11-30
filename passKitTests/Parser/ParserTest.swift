//
//  ParserTest.swift
//  passKitTests
//
//  Created by Danny Moesch on 18.08.18.
//  Copyright © 2018 Bob Sun. All rights reserved.
//

import XCTest
@testable import passKit

final class ParserTest: XCTestCase {
    func testInit() {
        [
            ("", "", "", []),
            ("a", "a", "", []),
            ("a\nb", "a", "b", ["b"]),
            ("a\n\nb", "a", "\nb", ["b"]),
            ("a\r\nb", "a", "b", ["b"]),
            ("a\nb\nc\n\nd", "a", "b\nc\n\nd", ["b", "c", "d"]),
        ].forEach { plainText, firstLine, additionsSection, purgedAdditionalLines in
            let parser = Parser(plainText: plainText)
            XCTAssertEqual(parser.firstLine, firstLine)
            XCTAssertEqual(parser.additionsSection, additionsSection)
            XCTAssertEqual(parser.purgedAdditionalLines, purgedAdditionalLines)
        }
    }

    func testGetKeyValuePair() {
        XCTAssert(Parser.getKeyValuePair(from: "key: value") == ("key", "value"))
        XCTAssert(Parser.getKeyValuePair(from: "a key: a value") == ("a key", "a value"))
        XCTAssert(Parser.getKeyValuePair(from: "key:value") == (nil, "key:value"))
        XCTAssert(Parser.getKeyValuePair(from: ": value") == (nil, "value"))
        XCTAssert(Parser.getKeyValuePair(from: "key: ") == ("key", ""))
        XCTAssert(Parser.getKeyValuePair(from: "otpauth://value") == ("otpauth", "otpauth://value"))
    }

    func testEmptyFiles() {
        XCTAssertEqual(Parser(plainText: "").additionFields, [])
        XCTAssertEqual(Parser(plainText: "\n").additionFields, [])
    }

    func testSimpleKeyValueLines() {
        let fields0 = Parser(plainText: "" | FIELD | LOGIN_FIELD | SECURE_URL_FIELD).additionFields
        let fields1 = Parser(plainText: "" | FIELD | "" | SECURE_URL_FIELD).additionFields

        XCTAssertEqual(fields0, [FIELD, LOGIN_FIELD, SECURE_URL_FIELD])
        XCTAssertEqual(fields1, [FIELD, SECURE_URL_FIELD])
    }

    func testLinesWithoutKey() {
        let fields0 = Parser(plainText: "" | "value").additionFields
        let fields1 = Parser(plainText: "" | LOGIN_FIELD | "value only" | INSECURE_URL_FIELD).additionFields
        let fields2 = Parser(plainText: "" | LOGIN_FIELD | USERNAME_FIELD | "value:only").additionFields
        let fields3 = Parser(plainText: "" | LOGIN_FIELD | "value 1" | "value 2").additionFields

        XCTAssertEqual(fields0, [Constants.unknown(1) => "value"])
        XCTAssertEqual(fields1, [LOGIN_FIELD, Constants.unknown(1) => "value only", INSECURE_URL_FIELD])
        XCTAssertEqual(fields2, [LOGIN_FIELD, USERNAME_FIELD, Constants.unknown(1) => "value:only"])
        XCTAssertEqual(fields3, [LOGIN_FIELD, Constants.unknown(1) => "value 1", Constants.unknown(2) => "value 2"])
    }

    func testMultilineValues() {
        [
            // Normal with one leading space
            (" a b" | " cd", "a b\ncd", []),
            // Normal with two leading spaces
            ("  a b" | "  cd", "a b\ncd", []),
            // Changing leading space lenght
            (" a b" | "  cd", "a b\n cd", []),
            // First leading space longer than others
            ("  a b" | " cd", "a b", [Constants.unknown(1) => " cd"]),
            // Empty first line
            ("  " | "  cd", "cd", []),
            // No leading space
            ("a b" | "cd", "", [Constants.unknown(1) => "a b", Constants.unknown(2) => "cd"]),
            // Characters with special meaning in value
            (" a: b" | " c: |" | " d", "a: b\nc: |\nd", []),
            // Empty value at end
            ("", "", []),
            // Empty value in between
            ("" | NOTE_FIELD, "", [NOTE_FIELD]),
        ].forEach { wrappedMultilineValue, content, additionalFields in
            let blockField = Parser(plainText: "" | MULTILINE_BLOCK_START | wrappedMultilineValue).additionFields
            XCTAssertEqual(blockField, [MULTILINE_BLOCK_START.title => content] + additionalFields)

            let lineField = Parser(plainText: "" | MULTILINE_LINE_START | wrappedMultilineValue).additionFields
            let contentWithoutLineBreaks = content.replacingOccurrences(of: "\n", with: " ")
            XCTAssertEqual(lineField, [MULTILINE_LINE_START.title => contentWithoutLineBreaks] + additionalFields)
        }
    }

    func testValuesContainingSeparator() {
        XCTAssert(Parser.getKeyValuePair(from: "key: a: b") == ("key", "a: b"))
    }

    func testIndentedValuesAndLists() {
        let fields = Parser(plainText: "" | "notes:" | "  first" | "" | "  second" | "tags:" | "  - one" | "  * two" | "pin!: 1234").additionFields
        XCTAssertEqual(fields, ["notes" => "first\n\nsecond", "tags" => "- one\n* two", "pin!" => "1234"])
    }

    func testUnindentedList() {
        let fields = Parser(plainText: "" | "codes:" | "- a" | "- b" | NOTE_FIELD.asString).additionFields
        XCTAssertEqual(fields, ["codes" => "- a\n- b", NOTE_FIELD])
    }

    func testValueContinuedOnIndentedLines() {
        let fields = Parser(plainText: "" | "note: first" | "  second").additionFields
        XCTAssertEqual(fields, ["note" => "first\nsecond"])
    }

    func testAttributesRoundTrip() {
        let additions = "user: me" | "notes:" | "  first" | "" | "  second" | "tags:" | "  - one" | "  - two" | TOTP_URL | "empty:"
        let attributes = Attribute.parse(additions)
        XCTAssertEqual(attributes, [
            Attribute(key: "user", value: "me"),
            Attribute(key: "notes", value: "first\n\nsecond"),
            Attribute(key: "tags", value: "- one\n- two"),
            Attribute(value: TOTP_URL),
            Attribute(key: "empty"),
        ])
        XCTAssertEqual(Attribute.serialize(attributes), additions)
    }

    func testListItems() {
        XCTAssertEqual(Attribute.listItems("- one\n* two\n-"), ["one", "two", ""])
        XCTAssertNil(Attribute.listItems("- one\ntwo"))
        XCTAssertNil(Attribute.listItems("-one"))
    }

    func testSecretKeys() {
        XCTAssert(Attribute.isSecretKey("pin!"))
        XCTAssertFalse(Attribute.isSecretKey("!"))
        XCTAssertEqual(Attribute.displayKey("pin !"), "pin")
        XCTAssertEqual(Attribute.displayKey("pin"), "pin")
    }
}
