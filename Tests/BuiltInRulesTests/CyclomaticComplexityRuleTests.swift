import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct CyclomaticComplexityRuleTests {
    private static let complexSwitchExample: Example = {
        var example = "func switcheroo() {\n"
        example += "    switch foo {\n"
        for index in (0...30) {
            example += "  case \(index):   print(\"\(index)\")\n"
        }
        example += "    }\n"
        example += "}\n"
        return Example(code: example)
    }()

    private static let complexSwitchInitExample: Example = {
        var example = "init() {\n"
        example += "    switch foo {\n"
        for index in (0...30) {
            example += "  case \(index):   print(\"\(index)\")\n"
        }
        example += "    }\n"
        example += "}\n"
        return Example(code: example)
    }()

    private static let complexIfExample: Example = {
        let nest = 22
        var example = "func nestThoseIfs() {\n"
        for index in (0...nest) {
            let indent = String(repeating: "    ", count: index + 1)
            example += indent + "if false != true {\n"
            example += indent + "   print \"\\(i)\"\n"
        }

        for index in (0...nest).reversed() {
            let indent = String(repeating: "    ", count: index + 1)
            example += indent + "}\n"
        }
        example += "}\n"
        return Example(code: example)
    }()

    private static func switchWithDefault(_ cases: String) -> String {
        "func f(_ n: Int, _ flag: Bool) -> Int { switch n {\n\(cases)\ndefault: return 0\n} }"
    }

    @Test
    func cyclomaticComplexity() {
        verifyRule(CyclomaticComplexityRule.description, commentDoesntViolate: true, stringDoesntViolate: true)
    }

    @Test
    func ignoresCaseStatementsConfigurationEnabled() {
        let baseDescription = CyclomaticComplexityRule.description
        let triggeringExamples = [Self.complexIfExample]
        let nonTriggeringExamples = baseDescription.nonTriggeringExamples + [Self.complexSwitchExample]

        let description = baseDescription.with(nonTriggeringExamples: nonTriggeringExamples)
                                         .with(triggeringExamples: triggeringExamples)

        verifyRule(description, ruleConfiguration: ["ignores_case_statements": true],
                   commentDoesntViolate: true, stringDoesntViolate: true)
    }

    @Test
    func ignoresCaseStatementsConfigurationDisabled() {
        let baseDescription = CyclomaticComplexityRule.description
        let triggeringExamples = baseDescription.triggeringExamples + [
            Self.complexSwitchExample,
            Self.complexSwitchInitExample,
        ]
        let nonTriggeringExamples = baseDescription.nonTriggeringExamples

        let description = baseDescription.with(nonTriggeringExamples: nonTriggeringExamples)
                                         .with(triggeringExamples: triggeringExamples)

        verifyRule(description, ruleConfiguration: ["ignores_case_statements": false],
                   commentDoesntViolate: true, stringDoesntViolate: true)
    }

    @Test
    func defaultThresholdsIncludeFunctionEntry() {
        let rule = CyclomaticComplexityRule()
        let source = [9, 10, 19, 20].map { count in
            let conditions = String(repeating: "if flag {}; ", count: count)
            return "func f\(count)(_ flag: Bool) { \(conditions)}"
        }.joined(separator: "\n")
        let violations = rule.validate(file: SwiftLintFile(contents: source)).sorted { $0.location < $1.location }
        #expect(violations.map(\.location.line) == [2, 3, 4])
        #expect(violations.map(\.severity) == [.warning, .warning, .error])
    }

    @Test
    func countsLongConjunction() {
        let condition = Array(repeating: "flag", count: 4000).joined(separator: " && ")
        let file = SwiftLintFile(contents: "func f(_ flag: Bool) -> Bool { \(condition) }")
        let violations = CyclomaticComplexityRule().validate(file: file)
        #expect(violations.map(\.severity) == [.error])
        #expect(violations.map(\.reason) == [
            "Function should have complexity 10 or less; currently complexity is 4000",
        ])
    }

    @Test(arguments: [(false, 5), (true, 4)])
    func countsCompoundGuardAndSwitch(_ ignoresCases: Bool, _ expected: Int) throws {
        let rule = try CyclomaticComplexityRule(configuration: ["warning": 0, "ignores_case_statements": ignoresCases])
        let file = SwiftLintFile(contents: """
            func f(_ value: Int?, _ a: Bool, _ b: Bool) {
                guard let value, a && b else { return }
                switch value {
                case 0: fallthrough
                case 1: break
                default: break
                }
            }
            """)
        #expect(rule.validate(file: file).map(\.reason) == [
            "Function should have complexity 0 or less; currently complexity is \(expected)",
        ])
    }

    @Test(arguments: [
        ("func f() -> Int { 42 }", 1),
        ("func f() { struct S { var x: Bool { true && false || true } } }", 1),
        ("func f() { var x: Bool { true && false || true } }", 1),
        ("func f() { var x: Bool { get { true || false } set { if newValue {} } } }", 1),
        ("func f() { var x = true && false { didSet { if x || oldValue {} } }; x = true }", 2),
        ("func f(_ flag: Bool) -> Bool { flag }", 1),
        ("func f(_ a: Bool, _ b: Bool, _ c: Bool) -> Bool { a && b || c }", 3),
        ("struct S { init(enabled: Bool = true && false) {} }", 1),
        ("func f(_ a: Bool, _ b: Bool) -> Bool { a || b }", 2),
        ("func f(_ a: Bool, _ b: Bool, _ c: Bool, _ f: Bool, _ k: Bool) { if a && b || c && (f || k) {} }", 6),
        (
            """
            func f(_ value: Int?, _ a: Bool, _ b: Bool) -> Int {
                guard let value, a || b else { return 0 }
                return value
            }
            """,
            4
        ),
        ("func f(_ value: Int?) { if case let value? = value, #available(iOS 17, *) { print(value) } }", 3),
        ("func f(_ x: Int) { guard case let n = x + 1, n > 0 else { return } }", 2),
        ("func f(_ x: Int?) { guard case let n? = x, n > 0 else { return } }", 3),
        ("func f(_ x: Int?) { guard case let n = x ?? 0, n > 0 else { return } }", 3),
        ("func f(_ a: Bool, _ b: Bool) { while a, b { break } }", 3),
        ("func f(_ a: Bool, _ b: Bool) { repeat {} while a && b }", 3),
        ("func f(_ value: Int?, _ flag: Bool) -> Int { value ?? (flag ? 1 : 0) }", 3),
        ("func f(_ value: String?) -> Int? { value?.count }", 1),
        ("func f(_ value: Int??) -> Int? { value??.advanced(by: 1) }", 1),
        ("func f(_ lookup: ((Int) -> [Int])?) -> Int? { lookup?(0).first }", 1),
        ("func f(_ values: [Int]?) -> Int? { values?[0] }", 1),
        ("func f(_ x: inout Int?, _ rhs: () -> Int) { x? = rhs() }", 1),
        ("func f(_ x: inout Int?, _ rhs: () -> Int) { x? += rhs() }", 1),
        ("func f() -> Int? { Int?.none }", 1),
        ("func f(_ value: String?) -> Int { value?.count ?? 0 }", 2),
        ("func f(_ values: [Int]?, _ flag: Bool) -> Int? { values?[flag ? 0 : 1] }", 2),
        ("func f(_ value: String?) { if let count = value?.count { print(count) } }", 2),
        ("func f(_ value: Any) -> Int? { value as? Int }", 1),
        ("func f(_ value: Any, _ read: () throws -> Int) -> (Int?, Int?) { (value as? Int, try? read()) }", 2),
        ("func f(_ value: Any, _ read: () throws -> Int) -> (Int, Int) { (value as! Int, try! read()) }", 1),
        ("func f(_ x: Any) { guard let n = x as? Int else { return }; print(n) }", 2),
        ("func f(_ x: Any) { if let n = ((x as? Int)) { print(n) } }", 2),
        ("func f(_ read: () throws -> Int) { if let n = try? read() { print(n) } }", 2),
        ("func f(_ read: () throws -> Int) { if let n = try? read() + 1 { print(n) } }", 2),
        ("func f(_ read: () throws -> Int, _ x: Int?) { if let n = (try? read()) ?? x { print(n) } }", 4),
        ("func f(_ read: () throws -> Int?) { while let n = (try? read()) { print(n) } }", 2),
        ("func f(_ x: Any, _ fallback: Int?) { if let n = x as? Int ?? fallback { print(n) } }", 3),
        (
            """
            func f(_ read: () async throws -> Any) async throws {
                if let n = try await read() as? Int { print(n) }
            }
            """,
            2
        ),
        (
            """
            func f(_ x: Any, _ read: () throws -> Int) {
                if let a = x as? Int, let b = try? read(), a > b { print(a) }
            }
            """,
            4
        ),
        ("func f(_ b: Bool) -> Int { switch b { case true: 1; case false: 2 } }", 2),
        ("func f(_ b: Bool) -> Int { switch b { case true: 1; default: 2 } }", 2),
        ("func f(_ b: Bool) -> Int { switch b { case true, false: 1 } }", 1),
        ("func f(_ value: Never) { switch value {} }", 1),
        ("func f(_ n: Int) -> Int { switch n { case _ where n > 0: 1; default: 0 } }", 2),
        ("func f(_ n: Int, _ flag: Bool) -> Int { switch n { case 0 where flag: 1; default: 0 } }", 3),
        (
            """
            func f(_ a: Bool, _ b: Bool) -> Int {
                switch a {
                case true: switch b { case true: 0; case false: 1 }
                case false: 2
                }
            }
            """,
            3
        ),
        (Self.switchWithDefault("""
            #if FIRST && DEBUG
            case 0, 1: return 0
            #else
            case 2: return 2
            #endif
            """), 3),
        (Self.switchWithDefault("""
            #if A
            case 0: fallthrough
            #endif
            case 1: return 1
            """), 2),
        (Self.switchWithDefault("""
            case 0: fallthrough
            #if A
            case 1: return 1
            #else
            case 2: return 2
            #endif
            """), 3),
        (Self.switchWithDefault("""
            #if A
            case 0: fallthrough
            #elseif B
            case 1: fallthrough
            #else
            case 2: fallthrough
            #endif
            case 3: return 3
            """), 2),
        (Self.switchWithDefault("""
            #if A
            case 0: fallthrough
            #endif
            case _ where flag: return 1
            """), 3),
        (
            """
            func f(_ values: [Int?]) {
                for case let value? in values where value > 0 { print(value) }
            }
            """,
            4
        ),
        ("func f(_ values: [(Int, Int)]) { for case (_, _) in values {} }", 2),
        (
            """
            func f(_ work: () throws -> Void, _ ignore: Bool) throws {
                do { try work() } catch where ignore { return }
            }
            """,
            3
        ),
        (Self.switchWithDefault("""
            case 0, 1: fallthrough
            case 2: return 1
            """), 2),
        (Self.switchWithDefault("""
            case 0: fallthrough
            case _ where flag: return 1
            """), 3),
        (Self.switchWithDefault("""
            case 0: fallthrough
            #if A
            case 1: return 1
            #endif
            case _ where flag: return 2
            """), 4),
        (Self.switchWithDefault("""
            case 0:
                #if A
                fallthrough
                #else
                fallthrough
                #endif
            case 1: return 1
            """), 2),
        (Self.switchWithDefault("""
            case 0:
                #if A
                fallthrough
                #else
                return 2
                #endif
            case _ where flag: return 1
            """), 4),
        (Self.switchWithDefault("""
            case 0: fallthrough
            #if A
            #endif
            case 1: return 1
            """), 2),
        (Self.switchWithDefault("""
            case 0:
                #if A
                print(n)
                #endif
                fallthrough
            case _ where flag: return 1
            """), 4),
        (Self.switchWithDefault("""
            case 0:
                print("A")
                fallthrough
            case 1: return 1
            """), 3),
        (Self.switchWithDefault("""
            case 0:
                print("A")
                if flag { fallthrough }
                return 0
            case 1: return 1
            """), 4),
        (
            """
            func f(_ value: Int??) -> Int {
                switch value {
                case let value??: return value
                case _: return 0
                }
            }
            """,
            2
        ),
        (
            """
            func f(_ a: Bool, _ b: Bool) -> Bool {
                #if ENABLED && (EXPERIMENTAL || DEBUG)
                return a && b
                #else
                return a || b
                #endif
            }
            """,
            3
        ),
    ])
    func reportsComplexity(_ source: String, _ expected: Int) throws {
        let rule = try CyclomaticComplexityRule(configuration: ["warning": 0])
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.map(\.reason) == [
            "Function should have complexity 0 or less; currently complexity is \(expected)",
        ])
    }

    @Test(arguments: [(false, 6), (true, 5)])
    func countsWhereConditions(_ ignoresCaseStatements: Bool, _ expected: Int) throws {
        let rule = try CyclomaticComplexityRule(configuration: [
            "warning": 0,
            "ignores_case_statements": ignoresCaseStatements,
        ])
        let file = SwiftLintFile(contents: """
            func f(_ value: Int, _ a: Bool, _ b: Bool) -> Bool {
                switch value {
                case _ where a && b, 0 where a || b, 1: return true
                default: return false
                }
            }
            """)
        let violations = rule.validate(file: file)
        #expect(violations.map(\.reason) == [
            "Function should have complexity 0 or less; currently complexity is \(expected)",
        ])
    }

    @Test
    func countsNestedDeclarationsSeparately() throws {
        let rule = try CyclomaticComplexityRule(configuration: ["warning": 0])
        let file = SwiftLintFile(contents: """
            func outer(_ flag: Bool = true || false) {
                func inner(_ value: Bool) -> Bool {
                    flag && value
                }
                struct Local {
                    func either(_ a: Bool, _ b: Bool) -> Bool { a || b }
                }
                _ = inner(true)
            }
            """)
        let violations = rule.validate(file: file).sorted { $0.location < $1.location }
        #expect(violations.map(\.reason) == [
            "Function should have complexity 0 or less; currently complexity is 1",
            "Function should have complexity 0 or less; currently complexity is 2",
            "Function should have complexity 0 or less; currently complexity is 2",
        ])
    }
}
