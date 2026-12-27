import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhonePresentationReviewTests {
    private func host(_ view: some View, width: CGFloat = 390,
                      insets: EdgeInsets = EdgeInsets(top: 59, bottom: 34)) -> TestHost {
        let host = TestHost(view, size: CGSize(width: width, height: 800), interfaceFamily: .phone)
        host.graph.setSafeAreaInsets(container: insets, keyboard: EdgeInsets())
        host.flush()
        host.finishAnimations()
        return host
    }

    @Test func sheetBarInheritsPresenterAppearance() throws {
        let phone = host(Text("Root").sheet(isPresented: .constant(true)) {
            Text("Body").navigationTitle("Title")
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Action") {} } }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .rightToLeft)
        .dynamicTypeSize(.accessibility1))
        let action = try #require(phone.view(withText: "Action"))
        #expect(action.absoluteFrame.midX > 195)
        guard case .text(let title) = phone.view(withText: "Title")?.content else {
            Issue.record("Missing sheet title")
            return
        }
        #expect(title.font.size > 34)
        var dark = phone.graph._environment
        dark.colorScheme = .dark
        #expect(title.color == Color.primary.resolve(in: dark))
        #expect(phone.allViews.contains {
            if case .shape(let shape) = $0.content { return shape.fill == Color.rgb(28 / 255, 28 / 255, 30 / 255) }
            return false
        })
    }

    @Test func sheetUsesOnlyOverlappingInsets() throws {
        let phone = host(Text("Root").sheet(isPresented: .constant(true)) {
            GeometryReader { proxy in
                Text("Top \(Int(proxy.safeAreaInsets.top))")
                Color.red.ignoresSafeArea()
            }
        })
        #expect(phone.texts.contains("Top 0"))
        func red() throws -> CGRect {
            try #require(phone.allViews.first { $0.content == .color(Color.red.resolve(in: EnvironmentValues())) }).absoluteFrame
        }
        #expect(try red() == CGRect(x: 0, y: 59, width: 390, height: 741))
        phone.resize(to: CGSize(width: 852, height: 390))
        phone.graph.setSafeAreaInsets(container: EdgeInsets(leading: 59, trailing: 59), keyboard: EdgeInsets())
        phone.flush()
        phone.finishAnimations()
        #expect(try red() == CGRect(x: 126, y: 0, width: 600, height: 390))
    }

    @Test func tallPopoverFitsBetweenSystemBarsAndKeyboard() throws {
        let safe = EdgeInsets(top: 59, leading: 30, bottom: 34, trailing: 10)
        let phone = host(Text("Anchor").popover(isPresented: .constant(true)) {
            Color.red.frame(idealHeight: 900, maxHeight: .infinity)
        }, insets: safe)
        for bottom in [CGFloat(0), 310] {
            phone.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: bottom))
            phone.flush()
            phone.finishAnimations()
            let card = try #require(phone.allViews.first {
                if case .shape(let shape) = $0.content { return shape.fill != nil }
                return false
            }).absoluteFrame
            #expect(card.minY >= 67 && card.maxY <= 792 - max(bottom, 34))
            #expect(card.minX >= 38 && card.maxX <= 372)
        }
    }

    private let locale = Locale(identifier: "en_US")
    private let utc = TimeZone(secondsFromGMT: 0)!
    private func date(_ month: Int, _ hour: Int = 9, _ minute: Int = 15) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: month, day: 15, hour: hour, minute: minute))!
    }

    private func picker(_ selection: Date, range: ClosedRange<Date>, component: DatePickerComponents) throws -> TestHost {
        let phone = host(DatePicker("End", selection: .constant(selection), in: range, displayedComponents: component)
            .environment(\.locale, locale)
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, utc))
        let label = component == .date ? "End, Date" : "End, Time"
        let tap = try #require(phone.allViews.first { $0.accessibility?.label == label }?.node?.actions.primary)
        tap()
        phone.flush()
        phone.finishAnimations()
        return phone
    }

    @Test(arguments: [1, 5])
    func calendarCanReachRangeFromInvalidSelection(month: Int) throws {
        let phone = try picker(date(month), range: date(3)...date(3, 17), component: .date)
        let validDay = try #require(phone.allViews.first { $0.accessibility?.label == "Sunday, March 15, 2026" })
        #expect(validDay.accessibility?.isDisabled == false)
    }

    @Test func disabledTimeRowsKeepLocalizedLabelsAndValues() throws {
        let phone = try picker(date(3), range: date(3, 9, 10)...date(3, 17), component: .hourAndMinute)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = utc
        for (label, value) in [("Hour", date(3, 18)), ("Minute", date(3, 9, 3))] {
            formatter.setLocalizedDateFormatFromTemplate("jmm")
            let spoken = formatter.string(from: value)
            let row = phone.allViews.first { $0.accessibility?.label == label && $0.accessibility?.value == spoken }
            #expect(row?.accessibility?.isDisabled == true)
            formatter.setLocalizedDateFormatFromTemplate("j")
            let text = label == "Hour" ? formatter.string(from: value) : "03"
            #expect(phone.texts.contains(text))
        }
    }
}
