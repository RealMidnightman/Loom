import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class KernelOrderedScanTests: XCTestCase {
    private static let searches: [EachOp] = [.find, .findIndex, .any, .all, .count, .filter]
    private static let comparisons: [BinaryOp] = [.lt, .le, .gt, .ge]
    private static let long = String(repeating: "peer", count: 20)
    private static let samples: [Value] = [
        .int(1), .double(1), .int(0), .double(-0.0), .int(2), .int(.max), .int(.min), .int(9007199254740993), .double(9007199254740992), .double(9.3e18),
        .double(.nan), .double(.infinity), .double(2.5), .bool(true), .bool(false), .null,
        .string("caf\u{E9}"), .string("cafe\u{301}"), .string("1"), .string("10"), .string(""), .string(long), .string(long + "x"),
        .list([.int(1)]), .list([]), .record(["id": .string("a"), "n": .int(1)]), .record([:]),
    ]

    private func scans(_ kernel: Kernel) -> Int {
        kernel.code.filter { $0.op == .scanFieldV || $0.op == .scanFieldS }.count
    }

    private func same(_ a: Value?, _ b: Value?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return KConstant.identical(a, b)
        default: return false
        }
    }

    private func pair(_ op: EachOp, _ body: [Instr], speculate: Bool) throws -> (Kernel, Kernel, [Expr]) {
        let program = [Expr(code: [.slot(0), .each(op, 1, 1)]), Expr(code: body)]
        let fused = try XCTUnwrap(Kernel.build(0, program, speculate: speculate))
        var compiler = KCompiler(program: program, speculate: false)
        compiler.inPlaceSlot = 99
        let general = try XCTUnwrap(compiler.compileRoot(program[0]))
        XCTAssertEqual(scans(fused), 1)
        XCTAssertFalse(fused.code.contains { $0.op == .loopTest })
        XCTAssertEqual(scans(general), 0)
        XCTAssertTrue(general.code.contains { $0.op == .loopTest })
        return (fused, general, program)
    }

    private func check(_ kernels: (Kernel, Kernel, [Expr]), _ slots: [Value], locals: [Value] = [.null], _ message: @autoclosure () -> String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let (fused, general, program) = kernels
        var steps = 0, expectedSteps = 0
        let got = fused.run(slots, ValueBuffer(locals), nil, program, &steps)
        let expected = general.run(slots, ValueBuffer(locals), nil, program, &expectedSteps)
        XCTAssertNotNil(got, message(), file: file, line: line)
        XCTAssertTrue(same(got, expected), message(), file: file, line: line)
        XCTAssertEqual(steps, expectedSteps, message(), file: file, line: line)
        XCTAssertTrue(same(got, VM.eval(program[0], slots: slots, locals: locals, env: nil, program: program)), message(), file: file, line: line)
        var limit = VM.stepLimit - steps
        XCTAssertTrue(same(fused.run(slots, ValueBuffer(locals), nil, program, &limit), got), message(), file: file, line: line)
        XCTAssertEqual(limit, VM.stepLimit, message(), file: file, line: line)
        limit = VM.stepLimit - steps + 1
        XCTAssertNil(fused.run(slots, ValueBuffer(locals), nil, program, &limit), message(), file: file, line: line)
    }

    private func rows(_ values: [Value]) -> [Value] {
        let mixed = values.enumerated().map { i, value -> Value in
            i % 2 == 0 ? .record(["id": value, "at": .int(i)]) : .record(["extra": .bool(true), "id": value, "at": .int(i)])
        }
        return [
            .list(values.map { .record(["id": $0]) }), .list(mixed + [.record(["at": .int(-1)]), .null, .int(4), .string("text"), .list([.int(1)])]), .list([]), .null, .int(3),
        ]
    }

    func testOrderedFieldScansMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        let lists = rows(KernelOrderedScanTests.samples)
        for op in KernelOrderedScanTests.searches {
            for comparison in KernelOrderedScanTests.comparisons {
                for speculate in [true, false] {
                    for field in [[Instr.local(1), .field(id)], [.localField(1, id)]] {
                        let bySlot = try pair(op, field + [.slot(1), .binary(comparison)], speculate: speculate)
                        let bySlotField = try pair(op, field + [.slot(2), .field(id), .binary(comparison)], speculate: speculate)
                        let byLocal = try pair(op, field + [.local(0), .binary(comparison)], speculate: speculate)
                        let byLocalField = try pair(op, field + [.localField(0, id), .binary(comparison)], speculate: speculate)
                        for key in KernelOrderedScanTests.samples {
                            let byConstant = key.isCollection ? nil : try pair(op, field + [.push(key), .binary(comparison)], speculate: speculate)
                            for (index, list) in lists.enumerated() {
                                let label = "\(op) \(comparison) \(key) list \(index) speculate \(speculate)"
                                let slots = [list, key, .record(["id": key])]
                                check(bySlot, slots, label)
                                check(bySlotField, slots, label)
                                check(byLocal, slots, locals: [key], label)
                                check(byLocalField, slots, locals: [.record(["id": key])], label)
                                if let byConstant { check(byConstant, slots, label) }
                            }
                        }
                    }
                }
            }
        }
    }

    func testOrderedItemScansMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        let lists = KernelOrderedScanTests.samples.map { Value.list([$0, .int(1), .string("a")]) } + [.list(KernelOrderedScanTests.samples), .list([]), .null, .string("rows")]
        for op in KernelOrderedScanTests.searches {
            for comparison in KernelOrderedScanTests.comparisons {
                for speculate in [true, false] {
                    let bySlot = try pair(op, [.local(1), .slot(1), .binary(comparison)], speculate: speculate)
                    let bySlotField = try pair(op, [.local(1), .slot(2), .field(id), .binary(comparison)], speculate: speculate)
                    let byLocal = try pair(op, [.local(1), .local(0), .binary(comparison)], speculate: speculate)
                    for key in KernelOrderedScanTests.samples {
                        let byConstant = key.isCollection ? nil : try pair(op, [.local(1), .push(key), .binary(comparison)], speculate: speculate)
                        for (index, list) in lists.enumerated() {
                            let label = "\(op) \(comparison) \(key) list \(index) speculate \(speculate)"
                            let slots = [list, key, .record(["id": key])]
                            check(bySlot, slots, label)
                            check(bySlotField, slots, label)
                            check(byLocal, slots, locals: [key], label)
                            if let byConstant { check(byConstant, slots, label) }
                        }
                    }
                }
            }
        }
    }

    func testOrderedScansChargeOnlyTheRowsBeforeTheHit() throws {
        let id = LoomFieldSite.make("id")
        let items = Value.list((0..<10).map { .int($0) })
        let records = Value.list((0..<10).map { .record(["id": .int($0)]) })
        for (body, list, cost) in [([Instr.local(1), .slot(1), .binary(.ge)], items, 4), ([.localField(1, id), .slot(1), .binary(.ge)], records, 5)] {
            let (fused, _, program) = try pair(.findIndex, body, speculate: true)
            for (key, passed, found) in [(0, 0, 0), (9, 9, 9), (10, 10, -1)] {
                var steps = 0
                XCTAssertEqual(fused.run([list, .int(key)], ValueBuffer([.null]), nil, program, &steps), .int(found))
                XCTAssertEqual(steps, fused.baseCost + cost * passed)
            }
        }
    }

    func testDocumentExpressionsUseTheOrderedScans() throws {
        let source = """
        state peers = []
        state sizes = []
        state from = 2
        state out = 0
        on scans() {
            out = [count(peers, p => p.unread > 0),
                   filter(peers, p => p.unread >= from),
                   any(sizes, s => s < from),
                   all(sizes, s => s <= from),
                   map(peers, p => findIndex(sizes, s => s > p.unread))]
        }
        VStack { Text("scan") }
        """
        let document = try LoomCompiler.compile(source)
        let peers = Value.list([.record(["unread": .int(0)]), .record(["unread": .int(5)])])
        let slots = [peers, .list([.int(1), .int(3)]), .int(2), .int(0)]
        let index = try XCTUnwrap(document.exprs.indices.first { index in
            document.exprs[index].code.contains { if case .makeList(5) = $0 { return true } else { return false } }
        })
        let kernel = try XCTUnwrap(Kernel.build(index, document.exprs))
        XCTAssertEqual(scans(kernel), 5)
        var steps = 0
        let result = try XCTUnwrap(kernel.run(slots, ValueBuffer([]), nil, document.exprs, &steps))
        XCTAssertEqual(result, VM.eval(document.exprs[index], slots: slots, locals: [], env: nil, program: document.exprs))
        XCTAssertEqual(result, .list([.int(1), .list([.record(["unread": .int(5)])]), .bool(true), .bool(false), .list([.int(0), .int(-1)])]))
    }

    func testOrderedScansSurviveTheirPackedForm() {
        let tests: [KFieldScan.Test] = [.less, .atMost, .greater, .atLeast, .itemLess, .itemAtMost, .itemGreater, .itemAtLeast]
        for op in KernelOrderedScanTests.searches {
            for test in tests {
                let scan = KFieldScan(KFieldScan(op: op, test: test, readsKeyField: true, cache: 32768).packed)
                XCTAssertEqual(scan?.op, op)
                XCTAssertEqual(scan?.test, test)
                XCTAssertEqual(scan?.cache, 32768)
                XCTAssertEqual(scan?.readsKeyField, true)
            }
        }
        XCTAssertNil(KFieldScan(KFieldScan(op: .map, test: .less, cache: 0).packed))
    }
}
