import Foundation
import Testing
@testable import AIRosterCore

@Test func percentFormats() {
    #expect(Format.percent(62.4) == "62%")
    #expect(Format.percent(50.5) == "51%")
    #expect(Format.percent(-5) == "0%")
    #expect(Format.percent(100.2) == "100%")
}

@Test func counterFormats() {
    #expect(Format.counter(0) == "0")
    #expect(Format.counter(950) == "950")
    #expect(Format.counter(1000) == "1k")
    #expect(Format.counter(1523) == "1.5k")
    #expect(Format.counter(21_113_588) == "21.1M")
    #expect(Format.counter(778_110_635) == "778.1M")
    #expect(Format.counter(1_200_000_000) == "1.2B")
}

@Test func windowNames() {
    #expect(Format.windowName(seconds: 18000) == "5-hour")
    #expect(Format.windowName(seconds: 604800) == "7-day")
    #expect(Format.windowName(seconds: 86400) == "daily")
    #expect(Format.windowName(seconds: 7200) == "2-hour")
    #expect(Format.windowName(seconds: 172800) == "2-day")
}

@Test func resetLabels() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(Format.resetLabel(until: now.addingTimeInterval(2 * 3600 + 13 * 60), now: now) == "resets in 2h 13m")
    #expect(Format.resetLabel(until: now.addingTimeInterval(27 * 3600), now: now) == "resets in 1d 3h")
    #expect(Format.resetLabel(until: now.addingTimeInterval(45 * 60), now: now) == "resets in 45m")
    #expect(Format.resetLabel(until: now.addingTimeInterval(-120), now: now) == "resetting")
    #expect(Format.resetLabel(until: now, now: now) == "resetting")
}
