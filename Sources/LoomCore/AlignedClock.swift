import Foundation

public final class LoomAlignedClock {
    public static let clockDidChange = Notification.Name("NSSystemClockDidChangeNotification")

    private let interval: Double
    private let now: () -> Double
    private let wait: (Double, @escaping () -> Void) -> () -> Void
    private let fire: () -> Bool
    private var due = 0.0
    private var cancelWait: () -> Void = {}
    private var isRunning = true

    init(interval: Double, now: @escaping () -> Double, wait: @escaping (Double, @escaping () -> Void) -> () -> Void, fire: @escaping () -> Bool) {
        (self.interval, self.now, self.wait, self.fire) = (interval, now, wait, fire)
        align()
    }

    static func multiple(of interval: Double, after time: Double) -> Double {
        time - time.truncatingRemainder(dividingBy: interval) + interval
    }

    func tick() {
        guard isRunning else { return }
        if fire() { align() } else { stop() }
    }

    func stop() {
        isRunning = false
        cancelWait()
    }

    private func align() {
        due = Self.multiple(of: interval, after: now())
        arm()
    }

    private func arm() {
        guard isRunning else { return }
        cancelWait()
        cancelWait = wait(max(0, due - now()), ring)
    }

    private func ring() {
        let rest = due - now()
        if rest <= 0 || rest > interval { tick() } else { arm() }
    }

    static func start(interval: Double, leeway: DispatchTimeInterval, fire: @escaping () -> Bool) -> () -> Void {
        let clock = LoomAlignedClock(interval: interval, now: { Date().timeIntervalSince1970 }, wait: { seconds, ring in
            let timers = [DispatchSource.makeTimerSource(queue: .main), DispatchSource.makeTimerSource(queue: .main)]
            timers[0].schedule(wallDeadline: .now() + seconds, leeway: leeway)
            timers[1].schedule(deadline: .now() + seconds, leeway: leeway)
            for timer in timers {
                timer.setEventHandler(handler: ring)
                timer.resume()
            }
            return { timers.forEach { $0.cancel() } }
        }, fire: fire)
        let token = NotificationCenter.default.addObserver(forName: clockDidChange, object: nil, queue: .main) { [weak clock] _ in clock?.tick() }
        return {
            NotificationCenter.default.removeObserver(token)
            clock.stop()
        }
    }
}
