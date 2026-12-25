#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import class LoomCore.LoomAlignedClock
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class WorkspaceTests: XCTestCase {
    private var workspace: PlatformWorkspace { WindowsPlatform(FakeOwner()).workspace }

    private func file(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-\(UUID().uuidString)-\(name)")
        try Data(name.utf8).write(to: url)
        return url
    }

    private func recycle(_ urls: [URL]) -> (moved: [URL: URL], error: Error?) {
        var result: (moved: [URL: URL], error: Error?) = ([:], nil)
        let done = expectation(description: "recycled")
        workspace.recycle(urls) { moved, error in
            XCTAssertTrue(Thread.isMainThread)
            result = (moved, error)
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    func testRecycledFilesMoveToTheRecycleBin() throws {
        let files = [try file("a #1.txt"), try file("東京.txt")]
        let result = recycle(files + files)
        XCTAssertNil(result.error)
        XCTAssertEqual(Set(result.moved.keys), Set(files))
        for (from, to) in result.moved {
            XCTAssertFalse(FileManager.default.fileExists(atPath: from.path))
            XCTAssertTrue(from.lastPathComponent.hasSuffix(try String(contentsOf: to, encoding: .utf8)))
            try FileManager.default.removeItem(at: to)
            let record = to.lastPathComponent.replacingOccurrences(of: "$R", with: "$I")
            try FileManager.default.removeItem(at: to.deletingLastPathComponent().appendingPathComponent(record))
        }
    }

    func testAFileThatIsNotThereIsAnError() throws {
        let result = recycle([URL(fileURLWithPath: #"C:\loom-missing\file.txt"#)])
        XCTAssertEqual(result.error as? WindowsWorkspaceError, .recycleFailed)
        XCTAssertTrue(result.moved.isEmpty)
    }

    func testMissingFilesAndOtherSchemesDoNotOpen() {
        XCTAssertFalse(workspace.openFile(#"C:\loom-missing\file.txt"#))
        XCTAssertFalse(workspace.open(URL(fileURLWithPath: #"C:\loom-missing\file.txt"#)))
        XCTAssertFalse(workspace.open(URL(string: "file://localhost/C$/Windows/win.ini")!))
        XCTAssertFalse(workspace.open(URL(string: "loom-unknown:value")!))
    }

    func testTheRegistryKeepsWhatIsWritten() {
        let registry = HostRegistry(), key = "Software\\Loom-" + UUID().uuidString, shell = key + "\\shell"
        let command = #""C:\Телеграм 1\App.exe" -- "%1""#, variable = Array(#"%TEMP%\a.exe"#.utf16) + [0]
        defer { XCTAssertEqual(RegDeleteTreeW(HKEY_CURRENT_USER, Array(key.utf16) + [0]), ERROR_SUCCESS) }
        XCTAssertNil(registry.string("", inUserKey: shell))
        for (name, value) in ["": command, "URL Protocol": "", "long": String(repeating: "a", count: 5_000)] {
            XCTAssertTrue(registry.setString(value, for: name, inUserKey: shell), name)
        }
        XCTAssertEqual(["", "URL Protocol", "long", "other"].map { registry.string($0, inUserKey: shell) }, [command, "", "", nil])
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(key.utf16) + [0], nil, DWORD(REG_EXPAND_SZ), variable, DWORD(variable.count * 2)), ERROR_SUCCESS)
        XCTAssertEqual(registry.string("", inUserKey: key), #"%TEMP%\a.exe"#)
        XCTAssertFalse(registry.hasPackageIdentity)
    }

    func testTheDefaultBrowserIsOnlyKnownForWebLinks() {
        XCTAssertNotNil(workspace.urlForApplication(toOpen: URL(string: "https://telegram.org")!))
        XCTAssertNil(HostShell().defaultProgID(forURLScheme: "loom-unknown"))
    }

    func testWaitingWindowsMessagesDoNotHoldBackBlocksForTheMainThread() {
        var ran = false
        for _ in 0..<3 { XCTAssertTrue(PostThreadMessageW(GetCurrentThreadId(), UINT(WM_NULL), 0, 0)) }
        DispatchQueue.main.async { ran = true }
        WindowsPlatform.drain()
        XCTAssertTrue(ran)
    }

    func testSleepAndWakeReachTheObserversOnTheMainThread() {
        let workspace = self.workspace
        var events: [String] = []
        let woke = expectation(description: "wake")
        let clock = NotificationCenter.default.addObserver(forName: LoomAlignedClock.clockDidChange, object: nil, queue: nil) { _ in events.append("clock") }
        defer { NotificationCenter.default.removeObserver(clock) }
        let sleep = workspace.observe(.willSleep) { events.append("sleep") }
        let wake = workspace.observe(.didWake) {
            XCTAssertTrue(Thread.isMainThread)
            events.append("wake")
            woke.fulfill()
        }
        HostSessionEvents.changed(sleeping: true)
        HostSessionEvents.changed(sleeping: false)
        wait(for: [woke], timeout: 10)
        XCTAssertEqual(events.filter { $0 != "clock" }, ["sleep", "wake"])
        XCTAssertEqual(events.filter { $0 == "clock" }.count, 1)
        sleep.cancel()
        wake.cancel()
    }

    private func sessionWindow() -> HWND? {
        HostSessionEvents.observers.queue.sync {}
        var window: HWND?, process: DWORD = 0
        repeat {
            window = FindWindowExW(nil, window, Array("LoomSessionWatch".utf16) + [0], nil)
            GetWindowThreadProcessId(window, &process)
        } while window != nil && process != GetCurrentProcessId()
        for _ in 0..<3 { SendMessageW(window, UINT(WM_NULL), 0, 0) }
        HostSessionEvents.observers.queue.sync {}
        return window
    }

    private func change(_ window: HWND, _ codes: [WPARAM]) {
        for code in codes { SendMessageW(window, UINT(WM_WTSSESSION_CHANGE), code, 0) }
        SendMessageW(window, UINT(WM_NULL), 0, 0)
        HostSessionEvents.observers.queue.sync {}
    }

    func testTheSignalsOfTheSessionArriveInOrder() throws {
        let queue = HostSessionEvents.observers.queue
        var signals: [WindowsSessionSignal] = []
        let observation = HostSessionEvents().observe { signal, _ in
            if signal != .displayPower(on: true) { signals.append(signal) }
        }
        defer { observation.cancel() }
        let window = try XCTUnwrap(sessionWindow())
        change(window, [])
        queue.sync { signals = [] }
        change(window, [7, 7, 4, 3, 8, 5])
        XCTAssertEqual(queue.sync { signals }, [.sessionLocked(true), .sessionLocked(true), .sessionConnected(false), .sessionConnected(true), .sessionLocked(false)])
    }

    func testTheSignalsKeepTheirPlaceBesideSleep() {
        let observers = HostSessionObservers(start: { _ in }, stop: {})
        var signals: [WindowsSessionSignal] = []
        let observation = observers.add { signal, _ in signals.append(signal) }
        observers.queue.sync {
            observers.receive(.notificationLost, from: 1)
            observers.send(.suspend)
        }
        XCTAssertEqual(observers.queue.sync { signals }, [.notificationLost, .suspend])
        observation.cancel()
        observers.send(.resume)
        XCTAssertEqual(observers.queue.sync { signals }, [.notificationLost, .suspend])
    }

    func testObserversShareOneWatchAndGetNothingFromAnEarlierOne() {
        var calls: [String] = [], heard: [String] = []
        let observers = HostSessionObservers(start: { calls.append("start \($0)") }, stop: { calls.append("stop") })
        let first = observers.add { signal, _ in heard.append("first \(signal)") }
        let second = observers.add { signal, _ in heard.append("second \(signal)") }
        observers.receive(.sessionLocked(true), from: 1)
        first.cancel()
        observers.receive(.sessionLocked(false), from: 1)
        observers.queue.sync {}
        XCTAssertEqual(calls, ["start 1"])
        XCTAssertEqual(heard.last, "second sessionLocked(false)")
        heard = []
        let third = observers.queue.sync { () -> PlatformObservation in
            observers.receive(.sessionLocked(true), from: 1)
            second.cancel()
            return observers.add { signal, _ in heard.append("third \(signal)") }
        }
        observers.receive(.sessionLocked(false), from: 3)
        observers.queue.sync {}
        third.cancel()
        observers.receive(.sessionLocked(true), from: 3)
        observers.queue.sync {}
        XCTAssertEqual(calls, ["start 1", "start 3", "stop"])
        XCTAssertEqual(heard, ["third sessionLocked(false)"])
    }

    func testObserversMayEndAnotherOneAsTheyAreReleased() {
        var calls: [String] = []
        let observers = HostSessionObservers(start: { calls.append("start \($0)") }, stop: { calls.append("stop") })
        let outer = { [inner = observers.add { _, _ in }] in observers.add { _, _ in withExtendedLifetime(inner) {} } }()
        observers.queue.sync {}
        outer.cancel()
        observers.queue.sync {}
        XCTAssertEqual(calls, ["start 1", "stop"])
    }

    func testTheStateOfTheDisplayIsPassedOn() {
        XCTAssertEqual((0...3).map { HostSessionEvents.signal(1, $0) }, [.displayPower(on: false), .displayPower(on: true), .displayPower(on: true), nil])
        XCTAssertEqual(HostSessionEvents.signal(2, 0), .notificationLost)
    }

    func testALockedScreenAndRemoteDesktopReachTheWorkspaceOnce() throws {
        let workspace = self.workspace, window = try XCTUnwrap(sessionWindow())
        var seen: [String] = []
        let names: [(PlatformWorkspaceEvent, String)] = [
            (.screenDidLock, "lock"), (.screenDidUnlock, "unlock"), (.sessionDidResignActive, "leave"), (.sessionDidBecomeActive, "return"),
        ]
        func events(after codes: [WPARAM]) -> [String] {
            change(window, codes)
            let delivered = expectation(description: "delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 10)
            defer { seen = [] }
            return seen
        }
        let observations = names.map { event, name in
            workspace.observe(event) {
                XCTAssertTrue(Thread.isMainThread)
                seen.append(name)
            }
        }
        defer { observations.forEach { $0.cancel() } }
        _ = events(after: [1, 8])
        XCTAssertEqual(events(after: [7, 7]), ["lock", "leave"])
        XCTAssertEqual(events(after: [4, 3]), [])
        XCTAssertEqual(events(after: [8]), ["unlock", "return"])
        XCTAssertEqual(events(after: [4, 3]), ["leave", "return"])
    }
}
#endif
