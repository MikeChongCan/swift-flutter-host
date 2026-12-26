import _SwiftUICore

extension FlutterBackend {
    // Both Flutter hosts need in-scene navigation. Neither supplies a desktop window toolbar.
    public var interfaceFamily: InterfaceFamily { .phone }
}
