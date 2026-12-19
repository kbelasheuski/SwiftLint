import SwiftLintCore
import SwiftSyntax
import SwiftSyntaxBuilder

@SwiftSyntaxRule(explicitRewriter: true, optIn: true)
struct IncompatibleConcurrencyAnnotationRule: Rule {
    var configuration = IncompatibleConcurrencyAnnotationConfiguration()

    static let description = RuleDescription(
        identifier: "incompatible_concurrency_annotation",
        name: "Incompatible Concurrency Annotation",
        description: "Declaration should be @preconcurrency to maintain compatibility with Swift 5",
        rationale: """
            Declarations that use concurrency features such as `@Sendable` closures, `Sendable` generic type
            arguments or `@MainActor` (or other global actors) should be annotated with `@preconcurrency`
            to ensure compatibility with Swift 5.

            This rule detects public declarations that require `@preconcurrency` and can automatically add
            the annotation.
            """,
        kind: .lint,
        minSwiftVersion: .six,
        nonTriggeringExamples: IncompatibleConcurrencyAnnotationRuleExamples.nonTriggeringExamples,
        triggeringExamples: IncompatibleConcurrencyAnnotationRuleExamples.triggeringExamples,
        corrections: IncompatibleConcurrencyAnnotationRuleExamples.corrections
    )
}

private extension IncompatibleConcurrencyAnnotationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ClassDeclSyntax) {
            collectViolations(node, introducer: node.classKeyword)
        }

        override func visitPost(_ node: EnumDeclSyntax) {
            collectViolations(node, introducer: node.enumKeyword)
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            collectViolations(node, introducer: node.funcKeyword)
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            collectViolations(node, introducer: node.initKeyword)
        }

        override func visitPost(_ node: ProtocolDeclSyntax) {
            collectViolations(node, introducer: node.protocolKeyword)
        }

        override func visitPost(_ node: StructDeclSyntax) {
            collectViolations(node, introducer: node.structKeyword)
        }

        override func visitPost(_ node: SubscriptDeclSyntax) {
            collectViolations(node, introducer: node.subscriptKeyword)
        }

        private func collectViolations(_ node: some WithModifiersSyntax & WithAttributesSyntax,
                                       introducer: TokenSyntax) {
            if preconcurrencyRequired(for: node, with: configuration.globalActors) {
                violations.append(at: introducer.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    final class Rewriter: ViolationsSyntaxRewriter<ConfigurationType> {
        override func visit(_ node: ClassDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: EnumDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: FunctionDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: InitializerDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: ProtocolDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: StructDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        override func visit(_ node: SubscriptDeclSyntax) -> DeclSyntax {
            super.visit(rewrite(node))
        }

        private func rewrite<T: WithModifiersSyntax & WithAttributesSyntax>(_ node: T) -> T {
            if preconcurrencyRequired(for: node, with: configuration.globalActors) {
                numberOfCorrections += 1
                return node.withPreconcurrencyPrepended
            }
            return node
        }
    }
}

private func preconcurrencyRequired(for syntax: some WithModifiersSyntax & WithAttributesSyntax,
                                    with globalActors: Set<String>) -> Bool {
    guard syntax.isPublic, !syntax.isPreconcurrency else {
        return false
    }

    // Check attributes for global actors.
    let attributeNames = syntax.attributes.compactMap { $0.as(AttributeSyntax.self)?.attributeNameText }
    if !globalActors.isDisjoint(with: attributeNames) || hasSendableRequirement(syntax) {
        return true
    }
    let visitor = SendableTypeVisitor(globalActors: globalActors)
    let (parameters, returnType) = signatureTypes(of: syntax)
    if let parameters, parameters.contains(where: { visitor.walk(tree: $0, handler: \.found) }) {
        return true
    }
    return returnType.map { visitor.walk(tree: $0, handler: \.found) } ?? false
}

private func signatureTypes(of syntax: some SyntaxProtocol) -> (FunctionParameterListSyntax?, TypeSyntax?) {
    if let function = syntax.as(FunctionDeclSyntax.self) {
        return (function.signature.parameterClause.parameters, function.signature.returnClause?.type)
    }
    if let initializer = syntax.as(InitializerDeclSyntax.self) {
        return (initializer.signature.parameterClause.parameters, nil)
    }
    if let subscriptDecl = syntax.as(SubscriptDeclSyntax.self) {
        return (subscriptDecl.parameterClause.parameters, subscriptDecl.returnClause.type)
    }
    return (nil, nil)
}

private func hasSendableRequirement(_ syntax: some SyntaxProtocol) -> Bool {
    let clause = syntax.asProtocol((any WithGenericParametersSyntax).self)?.genericWhereClause
    return clause?.requirements.contains { requirement in
        if case let .conformanceRequirement(conformance) = requirement.requirement {
            return conformance.rightType.isSendable
        }
        return false
    } == true
}

private extension WithAttributesSyntax where Self: WithModifiersSyntax {
    var isPreconcurrency: Bool {
        attributes.contains(attributeNamed: "preconcurrency")
    }

    var isPublic: Bool {
        modifiers.contains(keyword: .public) || modifiers.contains(keyword: .open)
    }

    var withPreconcurrencyPrepended: Self {
        let leadingWhitespace = Trivia(pieces: leadingTrivia.reversed().prefix(while: \.isSpaceOrTab).reversed())
        let attribute = AttributeListSyntax.Element.attribute("@preconcurrency")
            .with(\.leadingTrivia, leadingTrivia)
            .with(\.trailingTrivia, .newlines(1))
        return attributes.isEmpty
            ? with(\.leadingTrivia, leadingWhitespace).with(\.attributes, [attribute])
            : with(\.attributes, [attribute] + attributes.with(\.leadingTrivia, leadingWhitespace))
    }
}

private extension TypeSyntax {
    var isSendable: Bool {
        if let identifierType = `as`(IdentifierTypeSyntax.self) {
            return identifierType.name.text == "Sendable"
        }
        if let compositeType = `as`(CompositionTypeSyntax.self) {
            return compositeType.elements.contains(where: \.type.isSendable)
        }
        return false
    }
}

private final class SendableTypeVisitor: SyntaxVisitor {
    private(set) var found = false

    private let globalActors: Set<String>

    init(globalActors: Set<String>) {
        self.globalActors = globalActors
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: AttributedTypeSyntax) {
        if found {
            return
        }
        found = found || node.attributes.contains {
            if let attribute = $0.as(AttributeSyntax.self) {
                let name = attribute.attributeNameText
                return name == "Sendable" || globalActors.contains(name)
            }
            return false
        }
    }
}
