import CHost
import SwiftUI
import Trail
import XCTest
@testable import FlutterBackend

/// Test the exported entry point and actual scene on the main thread. The
/// fixed text metrics only exercise state and lifecycle, not device layout.
final class EditorTests: XCTestCase {
    func testDraftQuoteAndSaveAcrossTenVisits() throws {
        try MainActor.assumeIsolated {
            let size = CGSize(width: 390, height: 800)
            var previousID: Int32 = 0
            for _ in 1...10 {
                weak var released: ViewGraph?
                do {
                    let start = Array(#"{"name":"Hikers","guests":2}"#.utf8)
                    var info = sf_attach_info()
                    info.abi_version = SF_ABI_VERSION
                    info.metrics.width = 390
                    info.metrics.height = 800
                    info.metrics.pixel_ratio = 2
                    info.metrics.font_scale = 1
                    info.time = sf_monotonic_time()
                    info.post = { _, _ in true }
                    info.measure = { _, _, width, out in
                        guard width != -2, let out else { return 1 }
                        out[0] = 80
                        out[1] = 20
                        out[2] = 15
                        out[3] = 20
                        return 0
                    }
                    let record = start.withUnsafeBufferPointer { attachScreen(&info, $0.baseAddress!, Int32($0.count)) }
                    XCTAssertNotNil(record)
                    let host = try XCTUnwrap(Session.current)
                    defer { sf_detach(host.id) }
                    var time = info.time
                    var outgoing = [UInt8]()
                    @MainActor func collect(_ result: UnsafePointer<sf_record>) {
                        let bytes = result.pointee
                        outgoing.append(contentsOf: UnsafeBufferPointer(start: bytes.batch, count: Int(bytes.batch_length)))
                    }
                    @MainActor func reply() -> String {
                        collect(sf_timers(host.id))
                        defer { outgoing.removeAll() }
                        return String(decoding: outgoing, as: UTF8.self)
                    }
                    @MainActor func update(_ json: String) {
                        Array(json.utf8).withUnsafeBufferPointer {
                            collect(sf_event(host.id, 0, -76, 0, 0, 0, $0.baseAddress, Int32($0.count)))
                        }
                    }
                    released = host.graph
                    XCTAssertGreaterThan(host.id, previousID)
                    previousID = host.id
                    @MainActor func all(_ node: RenderNode) -> [RenderNode] {
                        [node] + node.children.flatMap { all($0) }
                    }
                    @MainActor func frame(_ viewport: CGSize) -> [RenderNode] {
                        for _ in 0..<4 {
                            time += 0.2
                            info.metrics.width = viewport.width
                            info.metrics.height = viewport.height
                            collect(sf_frame(host.id, time, &info.metrics))
                        }
                        return all(host.graph.renderer.root)
                    }
                    @MainActor func text(_ string: String, in nodes: [RenderNode]) -> Bool {
                        nodes.contains {
                            if case .text(let value) = $0.content { return value.string == string }
                            return false
                        }
                    }
                    host.setLocale("en-US")
                    let first = frame(size)
                    XCTAssertTrue(text("Edit group", in: first))
                    let field = try XCTUnwrap(first.first { $0.actions.setText != nil })
                    XCTAssertEqual(field.actions.currentText?()?.text, "Hikers")
                    let fieldID = try XCTUnwrap((field.handle as? SceneNode)?.id)
                    let focus = sf_event(host.id, fieldID, Session.Event.focusGained.rawValue, 0, 0, 0, nil, 0)
                    XCTAssertNotEqual(focus.pointee.flags & UInt32(SF_HAS_TEXT), 0)
                    collect(focus)
                    info.metrics.keyboard.bottom = 320
                    _ = frame(size)
                    let name = "  湖边  "
                    let end = Int32(name.utf16.count)
                    Array(name.utf8).withUnsafeBufferPointer { bytes in
                        collect(sf_edit(host.id, fieldID, 1, bytes.baseAddress, Int32(bytes.count), end, end, 0))
                    }
                    _ = frame(size)
                    XCTAssertTrue(reply().contains(#""name":"  湖边  ""#))
                    XCTAssertEqual(field.actions.currentText?()?.text, name)
                    collect(sf_event(host.id, fieldID, Session.Event.focusLost.rawValue, 0, 0, 0, nil, 0))
                    info.metrics.keyboard.bottom = 0
                    _ = frame(size)
                    XCTAssertEqual(sf_back(host.id).pointee.flags & UInt32(SF_HANDLED_BACK), 0)
                    let increment = try XCTUnwrap(first.first { $0.accessibility?.label?.hasSuffix("Increment") == true })
                    let stepID = try XCTUnwrap((increment.handle as? SceneNode)?.id)
                    collect(sf_event(host.id, stepID, Session.Event.primary.rawValue, 0, 0, 0, nil, 0))
                    _ = frame(size)
                    XCTAssertTrue(reply().contains(#""guests":3"#))
                    update(#"{"guests":2,"dollars":16}"#)
                    XCTAssertFalse(text("$16 total", in: frame(size)))
                    update(#"{"guests":3,"dollars":24}"#)
                    XCTAssertTrue(text("$24 total", in: frame(size)))
                    host.setLocale("zh-Hans")
                    let rotated = frame(CGSize(width: 800, height: 390))
                    XCTAssertTrue(text("编辑团体", in: rotated))
                    XCTAssertTrue(rotated.contains { $0.actions.currentText?()?.text == "  湖边  " })
                    let save = try XCTUnwrap(rotated.first { $0.accessibility?.label == "保存" && $0.actions.primary != nil })
                    let saveID = try XCTUnwrap((save.handle as? SceneNode)?.id)
                    collect(sf_event(host.id, saveID, Session.Event.primary.rawValue, 0, 0, 0, nil, 0))
                    let result = reply()
                    XCTAssertTrue(result.contains(#""saved":{"#))
                    XCTAssertTrue(result.contains(#""name":"湖边""#))
                    XCTAssertTrue(result.contains(#""guests":3"#))
                    XCTAssertNil(host.backend.screenUpdate)
                    XCTAssertEqual(host.stats.measures_outside_call, 0)
                }
                XCTAssertNil(released)
            }
        }
    }
}
