import CHost
import Foundation
import XCTest
@testable import FlutterBackend
import _SwiftUICore

// Synchronous XCTest runs on the process main thread. Linux's async test
// executor can run the main actor elsewhere, which cannot host a ViewGraph.
final class ScreenChannelTests: XCTestCase {
    func testUpdatesAndOneResultBelongToTheOpeningSession() throws {
        try MainActor.assumeIsolated {
            XCTAssertTrue(Thread.isMainThread)
            struct Update: Codable { let title: String }
            typealias Screen = ScreenChannel<Update, Int, String>
            let helper = SessionTests()
            let first = helper.session(Text("First")), second = helper.session(Text("Second"))
            defer { first.tearDown(); second.tearDown() }
            let screen = Screen(first.backend)
            var titles = [String]()
            screen.onUpdate { titles.append($0.title) }
            let update = try XCTUnwrap(first.backend.screenUpdate)
            update(#"{"title":"北"}"#)
            update("{}")
            update("")
            update(#"{"title":"South"}"#)
            XCTAssertEqual(titles, ["北", "South"])
            screen.send(12)
            screen.finish("done")
            screen.finish("again")
            screen.send(13)
            XCTAssertNil(first.backend.screenUpdate)
            XCTAssertEqual(Batch(first.takeBatch() ?? []).services, [
                .screen("12", final: false), .screen("\"done\"", final: true)
            ])
            XCTAssertFalse(second.backend.hasServices)
        }
    }

    func testClosingAVisitDropsTheReceiverAndRejectsLateWork() {
        MainActor.assumeIsolated {
            final class Receiver { var count = 0 }
            for _ in 0..<10 {
                let host = SessionTests().session(Text("Draft"))
                let screen = ScreenChannel<Int, Int, Int>(host.backend)
                weak var released: Receiver?
                do {
                    let receiver = Receiver()
                    released = receiver
                    screen.onUpdate { receiver.count = $0 }
                }
                XCTAssertNotNil(released)
                host.tearDown()
                XCTAssertNil(released)
                screen.send(1)
                screen.finish(2)
                XCTAssertFalse(host.backend.hasServices)
            }
        }
    }

    func testFailedAttachmentLeavesNoPendingScreenArguments() {
        MainActor.assumeIsolated {
            let previous = Session.makeScene
            Session.makeScene = nil
            defer { Session.makeScene = previous }
            var badInfo = sf_attach_info()
            let reply = Array(#""Hike""#.utf8).withUnsafeBufferPointer { bytes in
                attachSwiftScreen(&badInfo, bytes.baseAddress!, Int32(bytes.count)) {
                    (start: String, _: ScreenChannel<Int, Int, Int>) in Text(start)
                }
            }
            XCTAssertNil(reply)
            XCTAssertNil(Session.makeScene)
        }
    }

    func testOnlyAnExplicitStartCreatesTheGraph() throws {
        try MainActor.assumeIsolated {
            XCTAssertEqual(sf_check_threads(), 3)
            let previous = Session.makeScene
            Session.makeScene = nil
            defer { Session.makeScene = previous }
            var info = sf_attach_info()
            info.abi_version = SF_ABI_VERSION
            info.post = { _, _ in true }
            info.measure = { _, _, _, _ in 1 } // no layout during attach
            info.metrics.width = 360
            info.metrics.height = 640
            info.metrics.pixel_ratio = 2
            info.metrics.font_scale = 1
            var received = [String]()
            var updates = [String]()
            @MainActor func attach(_ json: String) -> Bool {
                Array(json.utf8).withUnsafeBufferPointer { bytes in
                    attachSwiftScreen(&info, bytes.baseAddress!, Int32(bytes.count)) {
                        (start: String, channel: ScreenChannel<Int, Int, Int>) in
                        channel.onUpdate { updates.append("\(start) \($0)") }
                        received.append(start)
                        return Text(start)
                    } != nil
                }
            }
            XCTAssertFalse(attach("{}"))
            XCTAssertNil(Session.current)
            for name in ["Hike", "Walk"] {
                XCTAssertTrue(attach(#""\#(name)""#))
                let id = try XCTUnwrap(Session.current?.id)
                XCTAssertNil(Session.makeScene)
                _ = sf_event(id, 0, -76, 0, 0, 0, nil, 2)
                _ = sf_event(id, 0, -76, 0, 0, 0, [49], -1)
                _ = sf_event(id - 1, 0, -76, 0, 0, 0, [49], 1)
                _ = sf_event(id, 0, -76, 0, 0, 0, [52, 50], 2)
                sf_detach(id)
                XCTAssertNil(Session.current)
                XCTAssertNil(sf_attach(&info))
            }
            XCTAssertEqual(received, ["Hike", "Walk"])
            XCTAssertEqual(updates, ["Hike 42", "Walk 42"])
        }
    }
}
