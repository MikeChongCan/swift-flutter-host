import Foundation

/// A reference to a shader function and its uniform arguments.
public struct Shader: Equatable, Sendable, ShapeStyle {
    public struct Argument: Equatable, Sendable {
        fileprivate enum Value: Equatable, Sendable {
            case floats([Float]), color(Color), bounds
            case unsupported(String)
        }

        fileprivate let value: Value

        public static var boundingRect: Self { Self(value: .bounds) }
        public static func color(_ color: Color) -> Self { Self(value: .color(color)) }
        public static func float<T: BinaryFloatingPoint>(_ x: T) -> Self { Self(value: .floats([Float(x)])) }
        public static func float2(_ point: CGPoint) -> Self { float2(point.x, point.y) }
        public static func float2<T: BinaryFloatingPoint>(_ x: T, _ y: T) -> Self { Self(value: .floats([Float(x), Float(y)])) }
        public static func float3<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T) -> Self { Self(value: .floats([Float(x), Float(y), Float(z)])) }
        public static func float4<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T, _ w: T) -> Self {
            Self(value: .floats([Float(x), Float(y), Float(z), Float(w)]))
        }
        public static func floatArray(_ array: [Float]) -> Self { Self(value: .unsupported("floatArray")) }
        public static func colorArray(_ array: [Color]) -> Self { Self(value: .unsupported("colorArray")) }
        public static func data(_ data: Data) -> Self { Self(value: .unsupported("data")) }
        public static func image(_ image: Image) -> Self { Self(value: .unsupported("image")) }
    }

    public let function: ShaderFunction
    public let arguments: [Argument]
    public var dithersColor = false

    public init(function: ShaderFunction, arguments: [Argument]) {
        self.function = function
        self.arguments = arguments
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        _resolvePaint(in: environment, bounds: nil)
    }

    func _resolvePaint(in environment: EnvironmentValues, bounds: CGRect?) -> ResolvedPaint {
        guard let shader = resolve(in: environment, bounds: bounds, use: "Shader as ShapeStyle") else {
            return .color(Color.clear.resolve(in: environment))
        }
        return .shader(shader)
    }

    func resolve(in environment: EnvironmentValues, bounds: CGRect? = nil, use: String) -> ResolvedShader? {
        guard let asset = function.library.asset(named: function.name) else {
            UnsupportedNotes.shared.add("\(use): \(function.name) needs a Flutter fragment shader asset")
            return nil
        }
        if let bounds, ![bounds.minX, bounds.minY, bounds.width, bounds.height].allSatisfy({ Float($0).isFinite }) {
            UnsupportedNotes.shared.add("\(use): shader bounds must be finite")
            return nil
        }
        var uniforms = [ResolvedShader.Uniform]()
        for argument in arguments {
            switch argument.value {
            case .floats(let values):
                guard values.allSatisfy(\.isFinite) else {
                    UnsupportedNotes.shared.add("\(use): shader uniforms must be finite")
                    return nil
                }
                uniforms.append(.floats(values))
            case .color(let value):
                let color = value.resolve(in: environment)
                let alpha = color.opacity
                let rgba = [color.red * alpha, color.green * alpha, color.blue * alpha, alpha]
                guard rgba.allSatisfy(\.isFinite) else {
                    UnsupportedNotes.shared.add("\(use): shader colors must be finite")
                    return nil
                }
                uniforms.append(.floats(rgba))
            case .bounds:
                uniforms.append(.bounds)
            case .unsupported(let kind):
                UnsupportedNotes.shared.add("\(use): \(kind) shader uniforms are unavailable in the Flutter shader binding")
                return nil
            }
        }
        if dithersColor { UnsupportedNotes.shared.add("\(use): apply color dithering in the Flutter fragment shader") }
        return ResolvedShader(asset: asset, uniforms: uniforms, bounds: bounds)
    }
}

@dynamicCallable
public struct ShaderFunction: Equatable, Sendable {
    public let library: ShaderLibrary
    public let name: String

    public init(library: ShaderLibrary, name: String) {
        self.library = library
        self.name = name
    }

    public func dynamicallyCall(withArguments args: [Shader.Argument]) -> Shader {
        Shader(function: self, arguments: args)
    }
}

/// Finds the app's precompiled Flutter fragment programs by function name.
@dynamicMemberLookup
public struct ShaderLibrary: Equatable, Sendable {
    private enum Source: Equatable, Sendable {
        case defaultAssets, assets([String: String]), metalURL(URL), metalData(Data)
    }

    private let source: Source
    private init(source: Source) { self.source = source }

    /// Maps `ShaderLibrary.someFunction(...)` to `shaders/someFunction.frag`.
    public static let `default` = ShaderLibrary(source: .defaultAssets)

    /// Maps Swift shader function names to Flutter shader asset keys, including package assets.
    public static func flutter(assets: [String: String]) -> ShaderLibrary { ShaderLibrary(source: .assets(assets)) }

    public static func bundle(_ bundle: Bundle) -> ShaderLibrary {
        bundle.bundleURL == Bundle.main.bundleURL ? .default : ShaderLibrary(source: .metalURL(bundle.bundleURL))
    }

    public init(url: URL) { self.init(source: .metalURL(url)) }
    public init(data: Data) { self.init(source: .metalData(data)) }

    public static subscript(dynamicMember name: String) -> ShaderFunction { Self.default[dynamicMember: name] }
    public subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: self, name: name) }

    fileprivate func asset(named name: String) -> String? {
        guard !name.isEmpty else { return nil }
        switch source {
        case .defaultAssets: return "shaders/\(name).frag"
        case .assets(let assets): return assets[name].flatMap { $0.isEmpty ? nil : $0 }
        case .metalURL, .metalData: return nil
        }
    }
}

public struct ResolvedShader: Hashable, Sendable {
    public enum Uniform: Hashable, Sendable {
        case floats([Float]), bounds
    }

    public let asset: String
    public let uniforms: [Uniform]
    public var bounds: CGRect?
    public var opacity = 1.0

    public func hash(into hasher: inout Hasher) {
        hasher.combine(asset)
        hasher.combine(uniforms)
        hasher.combine(bounds?.minX)
        hasher.combine(bounds?.minY)
        hasher.combine(bounds?.width)
        hasher.combine(bounds?.height)
        hasher.combine(opacity)
    }
}

public struct ResolvedShaderEffect: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case colorEffect, distortionEffect, layerEffect
        case colorShader, distortionShader, layerShader
    }

    public let kind: Kind
    public let shader: ResolvedShader
    public let maxSampleOffset: CGSize

    static func resolve(_ shader: Shader, kind: Kind, offset: CGSize, in environment: EnvironmentValues, use: String) -> Self? {
        guard offset.width.isFinite, offset.height.isFinite else {
            UnsupportedNotes.shared.add("\(use): maxSampleOffset must be finite")
            return nil
        }
        guard let program = shader.resolve(in: environment, use: use) else { return nil }
        return Self(kind: kind, shader: program, maxSampleOffset: offset)
    }
}

private struct _ShaderEffect: ViewModifier {
    typealias Body = Never
    let shader: Shader
    let enabled: Bool
    let kind: ResolvedShaderEffect.Kind
    let maxSampleOffset: CGSize

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        if !inputs.host.renderer.backend.supportsCompositing {
            let unsupported = modifier.project(inputs) { _UnsupportedModifier(name: $0.enabled ? "\($0.kind): requires the Flutter renderer" : nil) }
            return _UnsupportedModifier._makeView(modifier: unsupported, inputs: inputs, body: body)
        }
        let environment = inputs.environment
        let compositor = modifier.project(inputs) { value -> _ShaderCompositor in
            guard value.enabled, let effect = ResolvedShaderEffect.resolve(value.shader, kind: value.kind, offset: value.maxSampleOffset,
                                                                          in: environment.value, use: "\(value.kind)") else {
                return _ShaderCompositor(effects: [])
            }
            return _ShaderCompositor(effects: [effect])
        }
        return _ShaderCompositor._makeView(modifier: compositor, inputs: inputs, body: body)
    }
}

struct _ShaderCompositor: PlatformEffectModifier {
    static var pathComponent: String { "shaderEffect" }
    static var hasActions: Bool { false }
    let effects: [ResolvedShaderEffect]
    func effect(size: CGSize) -> DisplayEffect { effects.isEmpty ? .group : .shaderEffect(effects) }
}

extension View {
    public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some View {
        modifier(_ShaderEffect(shader: shader, enabled: isEnabled, kind: .colorEffect, maxSampleOffset: .zero))
    }

    public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View {
        modifier(_ShaderEffect(shader: shader, enabled: isEnabled, kind: .distortionEffect, maxSampleOffset: maxSampleOffset))
    }

    public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View {
        modifier(_ShaderEffect(shader: shader, enabled: isEnabled, kind: .layerEffect, maxSampleOffset: maxSampleOffset))
    }
}
