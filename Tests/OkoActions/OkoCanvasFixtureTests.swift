import Foundation
import XCTest
@testable import Oko

/// Holds the canvas renderer's statement parser (Design/present/canvas/spec.js) to Oko's.
/// Both read Design/present/canvas/fixtures/statements.json; check.mjs runs the same cases in node.
final class OkoCanvasFixtureTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Case: Decodable {
            let raw: String
            let expect: Expected?
            let error: ExpectedError?
        }
        struct Expected: Decodable, Equatable {
            let name: String
            let arguments: [Argument]
        }
        struct Argument: Decodable, Equatable {
            let name: String?
            let value: [String: Value]
        }
        struct ExpectedError: Decodable, Equatable {
            let line: Int
            let reason: String
        }
        let cases: [Case]
    }

    /// One tagged fixture value: {"integer": 420}, {"string": "a"}, {"numberArray": [1, 2]} and so on.
    private enum Value: Decodable, Equatable {
        case number(Double), string(String), bool(Bool), numbers([Double]), strings([String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) { self = .bool(value) }
            else if let value = try? container.decode(Double.self) { self = .number(value) }
            else if let value = try? container.decode(String.self) { self = .string(value) }
            else if let value = try? container.decode([Double].self) { self = .numbers(value) }
            else { self = .strings(try container.decode([String].self)) }
        }
    }

    func testOkoParserReadsEveryFixtureStatementAsTheRendererDoes() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Design/present/canvas/fixtures/statements.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty)

        for item in fixture.cases {
            switch OkoActionParser.parse(item.raw) {
            case .success(let actions):
                guard let expected = item.expect else {
                    XCTFail("Parsed but the fixture expects an error: \(item.raw)"); continue
                }
                XCTAssertEqual(actions.count, 1, item.raw)
                guard let action = actions.first else { continue }
                let arguments = action.arguments.map { Fixture.Argument(name: $0.name, value: Self.tagged($0.value)) }
                XCTAssertEqual(Fixture.Expected(name: action.name, arguments: arguments), expected, item.raw)
            case .failure(let error):
                guard let expected = item.error else {
                    XCTFail("Failed (\(error)) but the fixture expects a parse: \(item.raw)"); continue
                }
                guard case .invalidSyntax(let line, let reason) = error else {
                    XCTFail("Unexpected error \(error) for \(item.raw)"); continue
                }
                XCTAssertEqual(Fixture.ExpectedError(line: line, reason: reason), expected, item.raw)
            }
        }
    }

    private static func tagged(_ value: OkoActionValue) -> [String: Value] {
        switch value {
        case .integer(let v): ["integer": .number(Double(v))]
        case .number(let v): ["number": .number(v)]
        case .string(let v): ["string": .string(v)]
        case .bool(let v): ["bool": .bool(v)]
        case .numberArray(let v): ["numberArray": .numbers(v)]
        case .stringArray(let v): ["stringArray": v.isEmpty ? .numbers([]) : .strings(v)]
        }
    }
}
