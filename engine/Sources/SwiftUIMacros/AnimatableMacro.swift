import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct AnimatableMacro: MemberMacro, ExtensionMacro {
    private static let dynamicProperties: Set<String> = [
        "AccessibilityFocusState", "AppStorage", "Bindable", "Binding", "Environment", "EnvironmentObject",
        "FocusState", "GestureState", "Namespace", "ObservedObject", "Query", "ScaledMetric", "SceneStorage", "State", "StateObject",
    ]

    private static func baseName(_ syntax: some SyntaxProtocol) -> String {
        syntax.trimmedDescription.split(separator: ".").last.map(String.init) ?? ""
    }

    private static func isStored(_ binding: PatternBindingSyntax) -> Bool {
        guard let block = binding.accessorBlock else { return true }
        guard case .accessors(let accessors) = block.accessors else { return false }
        return accessors.allSatisfy { $0.accessorSpecifier.text == "willSet" || $0.accessorSpecifier.text == "didSet" }
    }

    private static func inferredType(_ expression: ExprSyntax?) -> String? {
        guard let expression else { return nil }
        if expression.is(FloatLiteralExprSyntax.self) { return "Double" }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-" || prefix.operator.text == "+" {
            return prefix.expression.is(FloatLiteralExprSyntax.self) ? "Double" : nil
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            let type = call.calledExpression.trimmedDescription
            if ["Double", "Float", "CGFloat", "CGPoint", "CGSize", "CGRect", "Angle"].contains(type) { return type }
        }
        return nil
    }

    public static func expansion(of attribute: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let structure = declaration.as(StructDeclSyntax.self) else {
            throw MacroExpansionErrorMessage("@Animatable requires a struct with value semantics")
        }
        let variables = structure.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
        if variables.contains(where: { variable in
            guard !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }) else { return false }
            return variable.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "animatableData" }
        }) { return [] }

        var fields: [(name: String, type: String)] = []
        var hadError = false
        for variable in variables where variable.bindingSpecifier.tokenKind == .keyword(.var) {
            if variable.modifiers.contains(where: { ["static", "class", "lazy"].contains($0.name.text) }) { continue }
            let attributes = Set(variable.attributes.compactMap { $0.as(AttributeSyntax.self) }.map { baseName($0.attributeName) })
            if attributes.contains("AnimatableIgnored") || !attributes.isDisjoint(with: dynamicProperties) { continue }
            for binding in variable.bindings where isStored(binding) {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.trimmedDescription,
                      let type = binding.typeAnnotation?.type.trimmedDescription ?? inferredType(binding.initializer?.value) else {
                    context.diagnose(Diagnostic(node: Syntax(binding), message: MacroExpansionErrorMessage(
                        "@Animatable needs a type for this stored property; add a type annotation or @AnimatableIgnored"
                    )))
                    hadError = true
                    continue
                }
                fields.append((name, type))
            }
        }
        if hadError { return [] }
        guard !fields.isEmpty else {
            throw MacroExpansionErrorMessage("@Animatable needs at least one mutable stored animatable property")
        }

        let access = structure.modifiers.first { ["public", "package"].contains($0.name.text) }.map { "\($0.name.text) " } ?? ""
        let types = fields.map { "_SwiftUICore._AnimatableDataOf<\($0.type)>" }.joined(separator: ", ")
        let getter = fields.map { "self.\($0.name).animatableData" }.joined(separator: ", ")
        let setter = fields.enumerated().map { index, field in
            let access = fields.count == 1 ? "newValue.value" : "newValue.value.\(index)"
            return "self.\(field.name).animatableData = \(access)"
        }.joined(separator: "\n")
        return ["""
        @MainActor \(raw: access)var animatableData: _SwiftUICore.AnimatableValues<\(raw: types)> {
            get { .init(\(raw: getter)) }
            set {
                \(raw: setter)
            }
        }
        """]
    }

    public static func expansion(of attribute: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
                                 in context: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        guard let structure = declaration.as(StructDeclSyntax.self), protocols.contains(where: { baseName($0) == "Animatable" }) else { return [] }
        if structure.inheritanceClause?.inheritedTypes.contains(where: { baseName($0.type) == "Animatable" }) == true { return [] }
        // The compiler can request this conformance while checking a refining
        // protocol such as Shape. Honor that request to supply its witness.
        return [try ExtensionDeclSyntax("extension \(type.trimmed): _SwiftUICore.Animatable {}")]
    }
}

/// The member macro reads this marker directly from the declaration syntax.
public struct AnimatableIgnoredMacro: AccessorMacro {
    public static func expansion(of attribute: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] { [] }
}
