import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class KernelListScanTests: XCTestCase {
    private static let searches: [EachOp] = [.find, .findIndex, .any, .all, .count, .filter]
    private static let long = String(repeating: "peer", count: 20)
    private static let samples: [Value] = [
        .int(1), .double(1), .int(0), .double(-0.0), .int(.max), .double(9.3e18), .double(.nan), .double(2.5), .bool(true), .bool(false), .null,
        .string("caf\u{E9}"), .string("cafe\u{301}"), .string("1"), .string(""), .string(long), .string(long + "x"),
        .list([.int(1)]), .list([.double(1)]), .list([]), .record(["id": .string("a"), "n": .int(1)]), .record(["id": .string("b")]), .record([:]),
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

    private func pair(_ op: EachOp, _ body: [Instr], speculate: Bool = true) throws -> (Kernel, Kernel, [Expr]) {
        let program = [Expr(code: [.slot(0), .each(op, 1, 1)]), Expr(code: body)]
        let fused = try XCTUnwrap(Kernel.build(0, program, speculate: speculate))
        var compiler = KCompiler(program: program, speculate: speculate)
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
        XCTAssertTrue(same(got, expected), message(), file: file, line: line)
        XCTAssertEqual(steps, expectedSteps, message(), file: file, line: line)
        guard let got else { return }
        XCTAssertTrue(same(got, VM.eval(program[0], slots: slots, locals: locals, env: nil, program: program)), message(), file: file, line: line)
        var limit = VM.stepLimit - steps
        XCTAssertTrue(same(fused.run(slots, ValueBuffer(locals), nil, program, &limit), got), message(), file: file, line: line)
        XCTAssertEqual(limit, VM.stepLimit, message(), file: file, line: line)
        limit = VM.stepLimit - steps + 1
        XCTAssertNil(fused.run(slots, ValueBuffer(locals), nil, program, &limit), message(), file: file, line: line)
    }

    private var lists: [Value] {
        let samples = KernelListScanTests.samples
        let mixed = samples.enumerated().map { i, value -> Value in
            i % 2 == 0 ? .record(["id": value, "at": .int(i)]) : .record(["extra": .bool(true), "id": value, "at": .int(i)])
        }
        return [
            .list(samples), .list(samples.map { .record(["id": $0]) }), .list(mixed + [.record(["at": .int(-1)]), .null, .int(4), .string("text"), .list([.int(1)])]),
            .list([.int(1), .int(2), .int(1)]), .list([.string("a"), .string("b")]), .list([]), .null, .int(3), .string("rows"), .record(["id": .int(1)]),
        ]
    }

    func testItemScansMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        for op in KernelListScanTests.searches {
            for comparison in [BinaryOp.eq, .ne] {
                for speculate in [true, false] {
                    let bySlot = try pair(op, [.local(1), .slot(1), .binary(comparison)], speculate: speculate)
                    let bySlotField = try pair(op, [.local(1), .slot(2), .field(id), .binary(comparison)], speculate: speculate)
                    let byLocal = try pair(op, [.local(1), .local(0), .binary(comparison)], speculate: speculate)
                    let byLocalField = try pair(op, [.local(1), .localField(0, id), .binary(comparison)], speculate: speculate)
                    for key in KernelListScanTests.samples {
                        let byConstant = key.isCollection ? nil : try pair(op, [.local(1), .push(key), .binary(comparison)], speculate: speculate)
                        for (index, rows) in lists.enumerated() {
                            let label = "\(op) \(comparison) \(key) list \(index) speculate \(speculate)"
                            let slots = [rows, key, .record(["id": key])]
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

    func testFieldTruthScansMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        for op in KernelListScanTests.searches {
            for speculate in [true, false] {
                for field in [[Instr.local(1), .field(id)], [.localField(1, id)]] {
                    for tail in [[], [Instr.unary(.not)]] {
                        let kernels = try pair(op, field + tail, speculate: speculate)
                        for (index, rows) in lists.enumerated() { check(kernels, [rows], "\(op) \(tail) list \(index) speculate \(speculate)") }
                        for value in KernelListScanTests.samples {
                            check(kernels, [.list([.record(["id": value]), .record(["id": .int(1)]), .record(["id": .null])])], "\(op) \(tail) \(value)")
                        }
                    }
                }
            }
        }
    }

    func testChangingShapesAndMissingFieldsMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        let absent = (0..<3).map { Value.record(["at": .int($0)]) }
        func turns(_ shapes: Int) -> [Value] {
            (0..<9).map { at in
                switch at % shapes {
                case 0: return .record(["id": .int(at % 2), "z": .int(1)])
                case 1: return .record(["at": .int(1), "id": .string("a")])
                default: return .record(["at": .int(1)])
                }
            }
        }
        let lists: [Value] = [.list(absent), .list(absent + [.record(["id": .null, "at": .int(3)])] + absent), .list([.record(["id": .int(1)])] + absent + [.record(["id": .bool(true)])]), .list(turns(2)), .list(turns(3))]
        for op in KernelListScanTests.searches {
            for speculate in [true, false] {
                let bodies: [[Instr]] = [[.localField(1, id)], [.localField(1, id), .unary(.not)], [.localField(1, id), .slot(1), .binary(.eq)], [.localField(1, id), .slot(1), .binary(.ne)]]
                for body in bodies {
                    let kernels = try pair(op, body, speculate: speculate)
                    for key in KernelListScanTests.samples {
                        for (index, rows) in lists.enumerated() { check(kernels, [rows, key], "\(op) \(body) \(key) list \(index) speculate \(speculate)") }
                    }
                }
            }
        }
    }

    func testFieldListsMatchTheGeneralKernel() throws {
        let id = LoomFieldSite.make("id")
        for speculate in [true, false] {
            for field in [[Instr.local(1), .field(id)], [.localField(1, id)]] {
                let kernels = try pair(.map, field, speculate: speculate)
                for (index, rows) in lists.enumerated() { check(kernels, [rows], "list \(index) speculate \(speculate)") }
            }
        }
    }

    func testScansChargeOnlyTheRowsBeforeTheHit() throws {
        let id = LoomFieldSite.make("id")
        let items = Value.list((0..<10).map { .int($0) })
        for (op, comparison) in [(EachOp.find, BinaryOp.eq), (.findIndex, .eq), (.any, .eq), (.all, .ne)] {
            let (fused, _, program) = try pair(op, [.local(1), .slot(1), .binary(comparison)])
            for (key, passed) in [(0, 0), (9, 9), (10, 10)] {
                var steps = 0
                XCTAssertNotNil(fused.run([items, .int(key)], ValueBuffer([.null]), nil, program, &steps))
                XCTAssertEqual(steps, fused.baseCost + 4 * passed)
            }
        }
        let rows = Value.list((0..<10).map { .record(["id": .bool($0 == 6)]) })
        for (body, passed, cost) in [([Instr.localField(1, id)], 6, 3), ([.localField(1, id), .unary(.not)], 0, 4)] {
            let (fused, _, program) = try pair(.any, body)
            var steps = 0
            XCTAssertEqual(fused.run([rows], ValueBuffer([.null]), nil, program, &steps), .bool(true))
            XCTAssertEqual(steps, fused.baseCost + cost * passed)
        }
    }

    func testScansStopAtTheWorkLimit() {
        let rows = (0..<10).map { Value.record(["id": .int($0)]) }
        for op in [EachOp.count, .filter] {
            var cache: UInt64 = 0, steps = VM.stepLimit - 10
            XCTAssertNil(KFieldScan(op: op, test: .truthy, cache: 0).run(rows, .null, &cache, ["id"], 0, &steps))
            XCTAssertEqual(steps, VM.stepLimit + 2)
            steps = VM.stepLimit - 10
            XCTAssertNil(KFieldScan(op: op, test: .falsy, cache: 0).run(rows, .null, &cache, ["id"], 0, &steps))
            XCTAssertEqual(steps, VM.stepLimit + 2)
            steps = VM.stepLimit - 10
            XCTAssertNil(KFieldScan(op: op, test: .itemEqual, cache: 0).runItems(rows, .int(1), &steps))
            XCTAssertEqual(steps, VM.stepLimit + 2)
        }
        var cache: UInt64 = 0, steps = VM.stepLimit - 29
        XCTAssertNil(KFieldScan(op: .map, test: .value, cache: 0).run(rows, .null, &cache, ["id"], 0, &steps))
        XCTAssertEqual(steps, VM.stepLimit - 29)
        steps = VM.stepLimit - 30
        XCTAssertEqual(KFieldScan(op: .map, test: .value, cache: 0).run(rows, .null, &cache, ["id"], 0, &steps), .list((0..<10).map { .int($0) }))
        XCTAssertEqual(steps, VM.stepLimit)
    }

    func testDocumentExpressionsUseTheScans() throws {
        let source = """
        state peers = []
        state chosen = []
        state out = 0
        on scans() {
            out = [filter(chosen, id => id != 2),
                   map(peers, p => p.id),
                   filter(peers, p => p.on),
                   filter(peers, p => !p.on),
                   map(peers, p => findIndex(chosen, id => id == p.id)),
                   filter(peers, p => !any(chosen, id => id == p.id)),
                   map(peers, p => map(p.rows, r => r.id))]
        }
        VStack { Text("scan") }
        """
        let document = try LoomCompiler.compile(source)
        let rows = Value.list([.record(["id": .int(1)]), .record(["id": .string("a")])])
        let peers = Value.list([.record(["id": .int(1), "on": .bool(true), "rows": rows]), .record(["id": .int(2), "on": .bool(false), "rows": .list([])])])
        let slots = [peers, .list([.int(2), .int(3)]), .int(0)]
        let index = try XCTUnwrap(document.exprs.indices.first { index in
            document.exprs[index].code.contains { if case .makeList(7) = $0 { return true } else { return false } }
        })
        let kernel = try XCTUnwrap(Kernel.build(index, document.exprs))
        XCTAssertEqual(scans(kernel), 7)
        var steps = 0
        let result = try XCTUnwrap(kernel.run(slots, ValueBuffer([]), nil, document.exprs, &steps))
        XCTAssertEqual(result, VM.eval(document.exprs[index], slots: slots, locals: [], env: nil, program: document.exprs))
        guard case let .list(parts) = result else { return XCTFail("no list") }
        XCTAssertEqual(parts[0], .list([.int(3)]))
        XCTAssertEqual(parts[1], .list([.int(1), .int(2)]))
        XCTAssertEqual(parts[4], .list([.int(-1), .int(0)]))
        XCTAssertEqual(parts[6], .list([.list([.int(1), .string("a")]), .list([])]))
    }

    func testOtherBodiesKeepTheLoop() throws {
        let id = LoomFieldSite.make("id")
        let bodies: [(EachOp, [Instr])] = [
            (.count, [.local(0)]), (.count, [.local(0), .unary(.not)]), (.count, [.localField(0, id), .unary(.neg)]), (.count, [.local(0), .slot(1), .binary(.lt)]),
            (.count, [.local(0), .push(.list([.int(1)])), .binary(.eq)]), (.count, [.localField(0, id), .unary(.not), .unary(.not)]),
            (.map, [.local(0)]), (.map, [.localField(0, id), .unary(.not)]), (.map, [.local(0), .slot(1), .binary(.eq)]), (.map, [.localField(1, id)]),
        ]
        for (op, body) in bodies {
            let kernel = try XCTUnwrap(Kernel.build(0, [Expr(code: [.slot(0), .each(op, 1, 0)]), Expr(code: body)]))
            XCTAssertEqual(scans(kernel), 0, "\(op) \(body)")
        }
        let range = try XCTUnwrap(Kernel.build(0, [Expr(code: [.push(.int(4)), .call(.range, 1), .each(.count, 1, 0)]), Expr(code: [.local(0), .slot(1), .binary(.ne)])]))
        XCTAssertEqual(scans(range), 0)
    }

    func testScanBytecodeIsValidated() {
        func builds(_ scan: KFieldScan, _ op: KOp, names: [String] = ["id"], name: Int32 = 0) -> Bool {
            Kernel(code: [KI(op: op, d: 0, a: 0, b: 0, c: scan.packed, e: name), KI(op: .ret)], consts: [], names: names, caches: 1, shapes: [], operands: [],
                   callees: [], sInit: [.null], values: 1, lists: 1, result: 0, baseCost: 1, usesEnvironment: false) != nil
        }
        for op in EachOp.allCases {
            XCTAssertEqual(builds(KFieldScan(op: op, test: .value, cache: 0), .scanFieldV), op == .map)
            XCTAssertFalse(builds(KFieldScan(op: op, test: .value, cache: 0), .scanFieldS))
            for test in [KFieldScan.Test.itemEqual, .itemUnequal, .truthy, .falsy] {
                XCTAssertEqual(builds(KFieldScan(op: op, test: test, cache: 0), .scanFieldV), op == .find || op == .filter)
                XCTAssertEqual(builds(KFieldScan(op: op, test: test, cache: 0), .scanFieldS), [.findIndex, .any, .all, .count].contains(op))
            }
        }
        XCTAssertTrue(builds(KFieldScan(op: .any, test: .itemEqual, cache: 0), .scanFieldS, names: []))
        XCTAssertFalse(builds(KFieldScan(op: .any, test: .truthy, cache: 0), .scanFieldS, names: []))
        XCTAssertFalse(builds(KFieldScan(op: .any, test: .truthy, cache: 1), .scanFieldS))
        XCTAssertFalse(builds(KFieldScan(op: .any, test: .falsy, readsKeyField: true, cache: 0), .scanFieldS))
        XCTAssertNil(KFieldScan(KFieldScan(op: .any, test: .value, cache: 0).packed))
        XCTAssertNil(KFieldScan(7 << 4 | Int32(EachOp.any.rawValue)))
        for test in [KFieldScan.Test.equal, .unequal, .itemEqual, .itemUnequal, .truthy, .falsy] {
            let scan = KFieldScan(KFieldScan(op: .filter, test: test, readsKeyField: test.comparesKey, cache: 32768).packed)
            XCTAssertEqual(scan?.test, test)
            XCTAssertEqual(scan?.op, .filter)
            XCTAssertEqual(scan?.cache, 32768)
            XCTAssertEqual(scan?.readsKeyField, test.comparesKey)
        }
    }
}
