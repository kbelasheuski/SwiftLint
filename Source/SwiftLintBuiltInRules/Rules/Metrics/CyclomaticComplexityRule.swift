import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule
struct CyclomaticComplexityRule: Rule {
    var configuration = CyclomaticComplexityConfiguration()

    static let description = RuleDescription(
        identifier: "cyclomatic_complexity",
        name: "Cyclomatic Complexity",
        description: "Complexity of function bodies should be limited.",
        rationale: """
            The initial complexity of each function or initializer is 1.
            Each condition, short-circuit operator (`&&`, `||`, `??`), ternary expression, and `try?` adds 1.
            Optional chains and conditional casts (`as?`) do not increase the complexity.

            SwiftLint counts an optional binding and its direct `try?` initializer as one decision.
            For a syntactically irrefutable `case` pattern, only the initializer can increase the complexity.

            In a `switch`, the patterns in one `case` count as one outcome.
            A case that contains only `fallthrough` shares an outcome with the next case.
            For `case _ where flag`, SwiftLint counts only `flag`.
            For N outcomes, SwiftLint adds `max(0, N - 1)`.
            With `ignores_case_statements: true`, SwiftLint ignores case dispatch but counts `where` conditions.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            """
            func f1() {
                if true {
                    for _ in 1..5 { }
                }
                if false { }
            }
            """,
            """
            func f(code: Int) -> Int {
                switch code {
                case 0: fallthrough
                case 1: return 1
                case 2: return 1
                case 3: return 1
                case 4: return 1
                case 5: return 1
                case 6: return 1
                case 7: return 1
                case 8: return 1
                default: return 1
                }
            }
            """,
            """
            func f1() {
                if true {}; if true {}; if true {}; if true {}; if true {}; if true {}
                func f2() {
                    if true {}; if true {}; if true {}; if true {}; if true {}
                }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            ↓func f1() {
                if true {
                    if true {
                        if false {}
                    }
                }
                if false {}
                let i = 0
                switch i {
                    case 1: break
                    case 2: break
                    case 3: break
                    case 4: break
                    default: break
                }
                for _ in 1...5 {
                    guard true else {
                        return
                    }
                }
            }
            """,
        ])
    )
}

private extension CyclomaticComplexityRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard let body = node.body else {
                return
            }

            // for legacy reasons, we try to put the violation in the static or class keyword
            let violationToken = node.modifiers.staticOrClassModifier ?? node.funcKeyword
            validate(body: body, violationToken: violationToken)
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard let body = node.body else {
                return
            }

            validate(body: body, violationToken: node.initKeyword)
        }

        private func validate(body: CodeBlockSyntax, violationToken: TokenSyntax) {
            let complexity = 1 + ComplexityVisitor(
                ignoresCaseStatements: configuration.ignoresCaseStatements
            ).walk(tree: body, handler: \.complexity)

            for parameter in configuration.params where complexity > parameter.value {
                let reason = "Function should have complexity \(configuration.length.warning) or less; " +
                             "currently complexity is \(complexity)"

                let violation = ReasonedRuleViolation(
                    position: violationToken.positionAfterSkippingLeadingTrivia,
                    reason: reason,
                    severity: parameter.severity
                )
                violations.append(violation)
                return
            }
        }
    }

    private enum CaseBody {
        case empty
        case fallthroughOnly
        case other
    }

    private class ComplexityVisitor: SyntaxVisitor {
        private(set) var complexity = 0
        let ignoresCaseStatements: Bool

        init(ignoresCaseStatements: Bool) {
            self.ignoresCaseStatements = ignoresCaseStatements
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: ForStmtSyntax) {
            complexity += 1
            if node.caseKeyword != nil, !isIrrefutable(node.pattern) {
                complexity += 1
            }
        }

        override func visitPost(_ node: ConditionElementSyntax) {
            if case let .matchingPattern(match) = node.condition, isIrrefutable(match.pattern) {
                return
            }
            if case let .optionalBinding(binding) = node.condition,
               binding.initializer?.value.isOptionalTry() == true {
                return
            }
            complexity += 1
        }

        override func visitPost(_: WhereClauseSyntax) {
            complexity += 1
        }

        override func visitPost(_: RepeatStmtSyntax) {
            complexity += 1
        }

        override func visitPost(_: CatchClauseSyntax) {
            complexity += 1
        }

        override func visitPost(_ node: SwitchExprSyntax) {
            if !ignoresCaseStatements {
                complexity += max(0, switchOutcomes(in: node.cases).count - 1)
            }
        }

        override func visitPost(_ node: BinaryOperatorExprSyntax) {
            switch node.operator.text {
            case "&&", "||", "??":
                complexity += 1
            default:
                break
            }
        }

        override func visitPost(_: UnresolvedTernaryExprSyntax) {
            complexity += 1
        }

        override func visitPost(_ node: TryExprSyntax) {
            if node.questionOrExclamationMark?.tokenKind == .postfixQuestionMark {
                complexity += 1
            }
        }

        override func visit(_: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            .skipChildren
        }

        override func visit(_: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
            .skipChildren
        }

        override func visit(_ node: IfConfigClauseSyntax) -> SyntaxVisitorContinueKind {
            if let elements = node.elements {
                walk(elements)
            }
            return .skipChildren
        }

        override func visit(_: MemberBlockSyntax) -> SyntaxVisitorContinueKind {
            .skipChildren
        }

        override func visit(_: AccessorBlockSyntax) -> SyntaxVisitorContinueKind {
            .skipChildren
        }

        private func switchOutcomes(
            in cases: SwitchCaseListSyntax,
            incomingFallthrough: Bool = false
        ) -> (count: Int, fallsThrough: Bool) {
            var count = 0
            var fallsThrough = incomingFallthrough
            for element in cases {
                if let branch = element.as(SwitchCaseSyntax.self) {
                    if !fallsThrough,
                       case let .case(label) = branch.label,
                       label.caseItems.allSatisfy({ $0.whereClause != nil && isIrrefutable($0.pattern) }) {
                        continue
                    }
                    let bodies = caseBodies(in: branch.statements)
                    fallsThrough = bodies.contains(.fallthroughOnly)
                    if bodies != [.fallthroughOnly] {
                        count += 1
                    }
                } else if let directive = element.as(IfConfigDeclSyntax.self) {
                    let outcomes = switchOutcomes(in: directive, incomingFallthrough: fallsThrough)
                    count += outcomes.count
                    fallsThrough = outcomes.fallsThrough
                }
            }
            return (count, fallsThrough)
        }

        private func switchOutcomes(
            in directive: IfConfigDeclSyntax,
            incomingFallthrough: Bool
        ) -> (count: Int, fallsThrough: Bool) {
            var count = 0
            var fallsThrough = incomingFallthrough && directive.clauses.last?.poundKeyword.tokenKind != .poundElse
            for clause in directive.clauses {
                let cases = clause.elements?.as(SwitchCaseListSyntax.self) ?? []
                let outcomes = switchOutcomes(in: cases, incomingFallthrough: incomingFallthrough)
                count += outcomes.count
                fallsThrough = fallsThrough || outcomes.fallsThrough
            }
            return (count, fallsThrough)
        }

        private func caseBodies(
            in statements: CodeBlockItemListSyntax,
            startingWith initial: Set<CaseBody> = [.empty]
        ) -> Set<CaseBody> {
            var bodies = initial
            for statement in statements {
                if let directive = statement.item.as(IfConfigDeclSyntax.self) {
                    let hasElse = directive.clauses.last?.poundKeyword.tokenKind == .poundElse
                    var alternatives: Set<CaseBody> = hasElse ? [] : bodies
                    for clause in directive.clauses {
                        let items = clause.elements?.as(CodeBlockItemListSyntax.self) ?? []
                        alternatives.formUnion(caseBodies(in: items, startingWith: bodies))
                    }
                    bodies = alternatives
                } else if statement.item.is(FallThroughStmtSyntax.self) {
                    bodies = Set(bodies.map { $0 == .empty ? .fallthroughOnly : .other })
                } else {
                    return [.other]
                }
            }
            return bodies
        }

        private func isIrrefutable(_ pattern: PatternSyntax) -> Bool {
            switch pattern.as(PatternSyntaxEnum.self) {
            case .identifierPattern, .wildcardPattern:
                return true
            case .valueBindingPattern(let binding):
                return isIrrefutable(binding.pattern)
            case .tuplePattern(let tuple):
                return tuple.elements.allSatisfy { isIrrefutable($0.pattern) }
            case .expressionPattern(let expressionPattern):
                return isIrrefutable(expressionPattern.expression)
            default:
                return false
            }
        }

        private func isIrrefutable(_ expression: ExprSyntax) -> Bool {
            switch expression.as(ExprSyntaxEnum.self) {
            case .discardAssignmentExpr:
                return true
            case .patternExpr(let pattern):
                return isIrrefutable(pattern.pattern)
            case .tupleExpr(let tuple):
                return tuple.elements.allSatisfy { isIrrefutable($0.expression) }
            default:
                return false
            }
        }
    }
}

private extension ExprSyntax {
    func isOptionalTry(inSequence: Bool = false) -> Bool {
        switch `as`(ExprSyntaxEnum.self) {
        case .tryExpr(let attempt):
            return attempt.questionOrExclamationMark?.tokenKind == .postfixQuestionMark
                || attempt.expression.isOptionalTry(inSequence: inSequence)
        case .awaitExpr(let awaitExpression):
            return awaitExpression.expression.isOptionalTry(inSequence: inSequence)
        case .sequenceExpr(let sequence):
            return sequence.elements.first?.isOptionalTry(inSequence: true) == true
        case .tupleExpr(let tuple) where !inSequence:
            return tuple.elements.onlyElement?.expression.isOptionalTry() == true
        default:
            return false
        }
    }
}

private extension DeclModifierListSyntax {
    var staticOrClassModifier: TokenSyntax? {
        first { element in
            let kind = element.name.tokenKind
            return kind == .keyword(.static) || kind == .keyword(.class)
        }?.name
    }
}
