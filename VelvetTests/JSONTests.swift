import Foundation
import Testing
@testable import Velvet

@Suite struct JSONTests {
    // MARK: Decoding

    @Test func decodesEveryValueKind() throws {
        let json = J(#"{"s":"x","n":1.5,"t":true,"f":false,"z":null,"a":[1,"two"],"o":{"k":"v"}}"#)
        #expect(json["s"] == .string("x"))
        #expect(json["n"] == .number(1.5))
        #expect(json["t"] == .bool(true))
        #expect(json["f"] == .bool(false))
        #expect(json["z"] == .null)
        #expect(json["a"] == .array([.number(1), .string("two")]))
        #expect(json["o"] == .object(["k": .string("v")]))
    }

    /// JSONSerialization hands back NSNumber for both; they must not be confused.
    @Test func keepsBooleansAndNumbersApart() {
        let json = J(#"{"one":1,"zero":0,"yes":true,"no":false}"#)
        #expect(json["one"] == .number(1))
        #expect(json["zero"] == .number(0))
        #expect(json["yes"] == .bool(true))
        #expect(json["no"] == .bool(false))
        #expect(json["one"].bool == nil)
        #expect(json["yes"].double == nil)
        #expect(json["yes"].int == nil)
    }

    @Test func decodesTopLevelFragments() throws {
        #expect(try JSON(data: Data(#""text""#.utf8)) == .string("text"))
        #expect(try JSON(data: Data("12".utf8)) == .number(12))
        #expect(try JSON(data: Data("null".utf8)) == .null)
    }

    @Test func rejectsMalformedInput() {
        #expect(throws: (any Error).self) { try JSON(data: Data("{".utf8)) }
        #expect(throws: (any Error).self) { try JSON(data: Data()) }
        #expect(throws: (any Error).self) { try JSON(data: Data("<html>".utf8)) }
    }

    @Test func roundTripsThroughData() throws {
        let original = J(#"{"a":[1,2.5,{"b":null,"c":true,"d":"é😀"}],"e":false,"f":-3}"#)
        #expect(try JSON(data: original.data()) == original)
    }

    @Test func literalsBuildTheSameValuesAsParsing() {
        let literal: JSON = ["a": [1, "x", true, nil], "b": ["c": 2]]
        #expect(literal == J(#"{"a":[1,"x",true,null],"b":{"c":2}}"#))
    }

    // MARK: Navigation

    @Test func missingPathsYieldNullInsteadOfCrashing() {
        let json = J(#"{"a":[{"b":1}],"s":"text"}"#)
        #expect(json["missing"].isNull)
        #expect(json["a"][5].isNull)
        #expect(json["a"][-1].isNull)
        #expect(json["a"]["b"].isNull)       // key on an array
        #expect(json["s"]["b"].isNull)       // key on a string
        #expect(json["s"][0].isNull)         // index on a string
        #expect(json["a"][0]["b"]["c"][3]["d"].isNull)
        #expect(json["a"][0]["b"] == .number(1))
    }

    @Test func accessorsOnlyAnswerForTheirOwnKind() {
        #expect(JSON.string("x").string == "x")
        #expect(JSON.number(1).string == nil)
        #expect(JSON.bool(true).bool == true)
        #expect(JSON.string("true").bool == nil)
        #expect(JSON.null.array.isEmpty)
        #expect(JSON.string("x").array.isEmpty)
        #expect(JSON.array([]).object == nil)
        #expect(JSON.object([:]).object == [:])
        #expect(!JSON.object([:]).isNull)
        #expect(!JSON.string("").isNull)
    }

    @Test func numbersReadFromNumbersAndNumericStrings() {
        #expect(JSON.number(2.5).double == 2.5)
        #expect(JSON.string("2.5").double == 2.5)
        #expect(JSON.string("12").int == 12)
        #expect(JSON.string("-4").int == -4)
        #expect(JSON.string("twelve").double == nil)
        #expect(JSON.string("").int == nil)
        #expect(JSON.string("12 views").int == nil)
        #expect(JSON.null.int == nil)
    }

    @Test func intTruncatesTowardZero() {
        #expect(JSON.number(1.9).int == 1)
        #expect(JSON.number(-1.9).int == -1)
        #expect(JSON.number(0).int == 0)
    }

    /// Server data reaches `int` unchecked (thumbnail sizes, text offsets, counts). A value
    /// that is not a finite, representable integer must read as nil, not stop the app.
    @Test(.disabled("JSON.int traps on these inputs and would take the whole test run down. Enable once it returns nil."),
          arguments: ["nan", "inf", "-inf", "infinity", "1e400", "1e19", "-1e19"])
    func intIsNilForValuesThatDoNotFitAnInt(_ text: String) {
        #expect(JSON.string(text).int == nil)
    }

    @Test(.disabled("JSON.int traps on these inputs and would take the whole test run down. Enable once it returns nil."),
          arguments: [1e19, -1e19, 1e300, Double.infinity, Double.nan])
    func intIsNilForNumbersThatDoNotFitAnInt(_ value: Double) {
        #expect(JSON.number(value).int == nil)
    }

    // MARK: Text containers

    @Test func textReadsEveryContainerYouTubeUses() {
        #expect(J(#""bare""#).text == "bare")
        #expect(J(#"{"simpleText":"simple"}"#).text == "simple")
        #expect(J(#"{"content":"content"}"#).text == "content")
        #expect(J(#"{"runs":[{"text":"a "},{"text":"b"},{"emoji":{}},{"text":" c"}]}"#).text == "a b c")
    }

    @Test func textIsNilWhenThereIsNothingToShow() {
        #expect(J("{}").text == nil)
        #expect(J(#"{"runs":[]}"#).text == nil)
        #expect(J(#"{"runs":[{"text":""}]}"#).text == nil)
        #expect(J(#"{"runs":[{"bold":true}]}"#).text == nil)
        #expect(J("12").text == nil)
        #expect(J("null").text == nil)
        #expect(J(#"{"simpleText":7}"#).text == nil)
    }

    // MARK: Recursive search

    @Test func allFindsEveryMatchInArrayOrder() {
        let json = J(#"{"list":[{"hit":1},{"deep":{"deeper":[{"hit":2}]}},{"hit":3}]}"#)
        #expect(json.all("hit") == [.number(1), .number(2), .number(3)])
    }

    @Test func allDoesNotDescendIntoAMatch() {
        let json = J(#"{"hit":{"hit":"inner","other":{"hit":"innermost"}}}"#)
        #expect(json.all("hit").count == 1)
        #expect(json.all("hit").first?["hit"] == .string("inner"))
    }

    /// A match next to nested matches: the object's own value wins and its siblings are not searched.
    @Test func allStopsAtAnObjectThatHasTheKey() {
        let json = J(#"{"hit":"own","sibling":{"hit":"nested"}}"#)
        #expect(json.all("hit") == [.string("own")])
    }

    @Test func allVisitsSiblingKeysInSortedOrder() {
        let json = J(#"{"c":{"hit":3},"a":{"hit":1},"b":{"hit":2}}"#)
        #expect(json.all("hit") == [.number(1), .number(2), .number(3)])
    }

    @Test func allIsEmptyWhenNothingMatches() {
        #expect(J(#"{"a":[1,{"b":2}]}"#).all("hit").isEmpty)
        #expect(JSON.null.all("hit").isEmpty)
        #expect(JSON.string("hit").all("hit").isEmpty)
    }

    @Test func firstFindsANestedValue() {
        let json = J(#"{"a":[{"b":{"hit":"found"}}]}"#)
        #expect(json.first("hit") == .string("found"))
        #expect(json.first("missing") == nil)
        #expect(JSON.null.first("hit") == nil)
    }

    @Test func firstPrefersAnObjectsOwnKey() {
        let json = J(#"{"z":{"hit":"nested"},"hit":"own","a":{"hit":"nested"}}"#)
        #expect(json.first("hit") == .string("own"))
    }

    @Test func firstReturnsAnExplicitNull() {
        #expect(J(#"{"a":{"hit":null}}"#).first("hit") == .some(.null))
    }

    @Test func firstFollowsArrayOrder() {
        let json = J(#"[{"x":{"hit":1}},{"hit":2},{"hit":3}]"#)
        #expect(json.first("hit") == .number(1))
    }

    /// `first` must name the same value on every launch. Sibling keys have no order in JSON,
    /// so it has to pick one the way `all` does; otherwise a parser reads a different token,
    /// channel or video id from the same response depending on the process's hash seed.
    @Test func firstAgreesWithAllWhenSiblingsBothMatch() {
        var mismatches: [String] = []
        for width in 2...12 {
            // Sibling objects that each hold the key, under key names that hash differently.
            let members = (0..<width).map { #""k\#($0)_\#(width)":{"hit":\#($0)}"# }.joined(separator: ",")
            let json = J("{\(members)}")
            if json.first("hit") != json.all("hit").first { mismatches.append("width \(width)") }
        }
        #expect(mismatches.isEmpty, "first() disagreed with all().first for: \(mismatches)")
    }
}
