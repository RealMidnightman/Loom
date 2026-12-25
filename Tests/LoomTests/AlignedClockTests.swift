import XCTest
@testable import LoomCore

private final class Computer {
    enum Step { case work(until: String), jump(to: String), notice }

    private static let midnight = 1_766_620_800.0

    private let hasWallTimers: Bool
    private var wall: Double
    private var wallDue = 0.0
    private var rest = 0.0
    private var ring: (() -> Void)?
    private(set) var ticks: [String] = []
    private(set) var clock: LoomAlignedClock!
    var answer: () -> Bool = { true }
    var isArmed: Bool { ring != nil }

    init(at time: String = "12:00:10", hasWallTimers: Bool = true) {
        self.hasWallTimers = hasWallTimers
        wall = Self.seconds(time)
        clock = LoomAlignedClock(interval: 60, now: { [unowned self] in wall }, wait: { [unowned self] seconds, ring in
            XCTAssertNil(self.ring)
            (wallDue, rest, self.ring) = (wall + seconds, seconds, ring)
            return { [unowned self] in self.ring = nil }
        }, fire: { [unowned self] in
            ticks.append(Self.text(wall))
            return answer()
        })
    }

    private static func seconds(_ time: String) -> Double {
        time.split(separator: ":").reduce(0) { $0 * 60 + Double($1)! } + midnight
    }

    private static func text(_ time: Double) -> String {
        let seconds = Int(time - midnight)
        return [seconds / 3600, seconds / 60 % 60, seconds % 60].map { ($0 < 10 ? "0" : "") + String($0) }.joined(separator: ":")
    }

    func run(_ steps: [Step]) {
        for step in steps {
            switch step {
            case .notice: clock.tick()
            case let .jump(time):
                wall = Self.seconds(time)
                if hasWallTimers, wallDue <= wall { ring?() }
            case let .work(time):
                let end = Self.seconds(time)
                while let ring, case let left = hasWallTimers ? min(rest, wallDue - wall) : rest, wall + left <= end {
                    (wall, rest) = (wall + left, rest - left)
                    ring()
                }
                (wall, rest) = (end, rest - end + wall)
            }
        }
    }
}

final class AlignedClockTests: XCTestCase {
    func testMinutesTickOnTheMinuteAfterSleepAndWhenTheClockIsSet() {
        let sleep: [Computer.Step] = [.work(until: "12:01:30"), .jump(to: "12:11:50")]
        let days: [(name: String, wallTimers: [Bool], steps: [Computer.Step], ticks: [String])] = [
            ("awake", [true, false], [.work(until: "12:03:30")], ["12:01:00", "12:02:00", "12:03:00"]),
            ("sleep", [true], sleep + [.work(until: "12:13:10")], ["12:01:00", "12:11:50", "12:12:00", "12:13:00"]),
            ("sleep, the host reports it", [false], sleep + [.notice, .work(until: "12:13:10")], ["12:01:00", "12:11:50", "12:12:00", "12:13:00"]),
            ("sleep, nobody reports it", [false], sleep + [.work(until: "12:14:10")], ["12:01:00", "12:12:20", "12:13:00", "12:14:00"]),
            ("sleep within a minute", [true], [.work(until: "12:01:10"), .jump(to: "12:01:40"), .work(until: "12:03:10")], ["12:01:00", "12:02:00", "12:03:00"]),
            ("set forward", [true], [.work(until: "12:00:30"), .jump(to: "15:20:15"), .work(until: "15:22:10")], ["15:20:15", "15:21:00", "15:22:00"]),
            ("set back an hour", [true, false], [.work(until: "12:00:30"), .jump(to: "11:00:25"), .work(until: "11:03:10")], ["11:00:55", "11:01:00", "11:02:00", "11:03:00"]),
            ("set back within a minute", [true, false], [.work(until: "12:00:50"), .jump(to: "12:00:20"), .work(until: "12:02:10")], ["12:01:00", "12:02:00"]),
        ]
        for day in days {
            for hasWallTimers in day.wallTimers {
                let computer = Computer(hasWallTimers: hasWallTimers)
                computer.run(day.steps)
                XCTAssertEqual(computer.ticks, day.ticks, "\(day.name), wall timers: \(hasWallTimers)")
            }
        }
        let onTheMinute = Computer(at: "12:00:00")
        onTheMinute.run([.work(until: "12:01:59")])
        XCTAssertEqual(onTheMinute.ticks, ["12:01:00"])
    }

    func testAStoppedClockStaysSilent() {
        for stopsInside in [false, true] {
            let computer = Computer()
            computer.answer = { [unowned computer] in
                if stopsInside { computer.clock.stop() }
                return stopsInside
            }
            computer.run([.work(until: "12:05:00"), .notice, .work(until: "12:07:00")])
            XCTAssertEqual(computer.ticks, ["12:01:00"])
            XCTAssertFalse(computer.isArmed)
        }
    }

    func testRealTimersTickOncePerMultipleAndAreReleased() {
        var times: [Double] = []
        let done = expectation(description: "ticks"), settled = expectation(description: "settled")
        weak var kept: NSObject?
        var cancel = {}
        do {
            let token = NSObject()
            kept = token
            cancel = LoomAlignedClock.start(interval: 0.25, leeway: .milliseconds(5)) {
                _ = token
                times.append(Date().timeIntervalSince1970)
                if times.count == 5 { done.fulfill() }
                return true
            }
        }
        wait(for: [done], timeout: 10)
        let multiples = times.map { ($0 / 0.25).rounded(.down) }
        XCTAssertEqual(multiples, Array(Set(multiples)).sorted())
        cancel()
        cancel = {}
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { settled.fulfill() }
        wait(for: [settled], timeout: 10)
        XCTAssertEqual(times.count, 5)
        XCTAssertNil(kept)
    }
}
