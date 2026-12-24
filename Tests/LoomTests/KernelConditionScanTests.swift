import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class KernelConditionScanTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private static let searches: [EachOp] = [.find, .findIndex, .any, .all, .count, .filter]
    private static let comparisons: [BinaryOp] = [.eq, .ne, .lt, .le, .gt, .ge]
    private static let long = String(repeating: "peer", count: 20)
    private static let samples: [Value] = [
        .int(1), .double(1), .int(0), .double(-0.0), .int(2), .int(.max), .int(.min), .int(9007199254740993), .double(9007199254740992), .double(9.3e18),
        .double(.nan), .double(.infinity), .double(2.5), .bool(true), .bool(false), .null,
        .string("caf\u{E9}"), .string("cafe\u{301}"), .string("1"), .string("10"), .string(""), .string("e"), .string(long), .string(long + "x"),
        .list([.int(1)]), .list([.double(1), .string("1")]), .list((0..<40).map { .int($0) }), .list([]), .record(["id": .string("a"), "n": .int(1)]), .record([:]),
    ]

    private func scans(_ kernel: Kernel) -> Int {
        kernel.code.filter { $0.op == .scanRowsV || $0.op == .scanRowsS }.count
    }

    private func same(_ a: Value?, _ b: Value?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return KConstant.identical(a, b)
        default: return false
        }
    }

    private func general(_ program: [Expr]) throws -> Kernel {
        var compiler = KCompiler(program: program, speculate: false)
        compiler.inPlaceSlot = 99
        let kernel = try XCTUnwrap(compiler.compileRoot(program[0]))
        XCTAssertEqual(scans(kernel), 0)
        XCTAssertTrue(kernel.code.contains { $0.op == .loopTest })
        return kernel
    }

    private func pair(_ op: EachOp, _ body: [Instr], speculate: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws -> (Kernel, Kernel, [Expr]) {
        let program = [Expr(code: [.slot(0), .each(op, 1, 1)]), Expr(code: body)]
        let fused = try XCTUnwrap(Kernel.build(0, program, speculate: speculate), file: file, line: line)
        XCTAssertEqual(scans(fused), 1, "\(op) \(body)", file: file, line: line)
        XCTAssertFalse(fused.code.contains { $0.op == .loopTest }, "\(op) \(body)", file: file, line: line)
        return (fused, try general(program), program)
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

    private func joined(_ op: BinaryOp, _ left: [Instr], _ right: [Instr]) -> [Instr] {
        func shifted(_ code: [Instr], _ offset: Int) -> [Instr] {
            code.map { instruction in
                guard case let .shortCircuit(op, target) = instruction else { return instruction }
                return .shortCircuit(op, target + Int32(offset))
            }
        }
        return left + [.shortCircuit(op, Int32(left.count + 1 + right.count))] + shifted(right, left.count + 1)
    }

    private func randomSubject(_ rng: inout Seeded) -> [Instr] {
        let name = ["a", "b", "c", "missing"].randomElement(using: &rng) ?? "a"
        switch Int.random(in: 0..<8, using: &rng) {
        case 0: return [.local(1)]
        case 1, 2: return [.local(1), .field(name)]
        default: return [.localField(1, LoomFieldSite.make(name))]
        }
    }

    private func randomKey(_ rng: inout Seeded) -> [Instr] {
        switch Int.random(in: 0..<6, using: &rng) {
        case 0: return [.push(KernelConditionScanTests.samples.randomElement(using: &rng) ?? .null)]
        case 1, 2: return [.slot(1)]
        case 3 where Bool.random(using: &rng): return [.push(.string("1")), .push(.string("10")), .push(.int(1)), .makeList(3)]
        case 3: return [.slot(2), .field("a")]
        case 4: return [.local(0)]
        default: return [.localField(0, LoomFieldSite.make("b"))]
        }
    }

    private func randomCondition(_ rng: inout Seeded, depth: Int) -> [Instr] {
        if depth > 0, Int.random(in: 0..<4, using: &rng) != 0 {
            if Int.random(in: 0..<5, using: &rng) == 0 { return randomCondition(&rng, depth: depth - 1) + [.unary(.not)] }
            let left = randomCondition(&rng, depth: depth - 1), right = randomCondition(&rng, depth: depth - 1)
            return joined(Bool.random(using: &rng) ? .and : .or, left, right)
        }
        if depth > 0, Bool.random(using: &rng) {
            let left = randomCondition(&rng, depth: depth - 1), right = Bool.random(using: &rng) ? randomSubject(&rng) : [.slot(1)]
            return left + right + [.binary(Bool.random(using: &rng) ? .and : .or)]
        }
        let comparison = KernelConditionScanTests.comparisons.randomElement(using: &rng) ?? .eq
        let subject = randomSubject(&rng), key = randomKey(&rng)
        switch Int.random(in: 0..<10, using: &rng) {
        case 0, 1: return subject
        case 2: return key[0].isPush ? subject : key
        case 3: return subject + key + [.call(.contains, 2)]
        case 4: return key + subject + [.call(.contains, 2)]
        case 5: return key + subject + [.binary(comparison)]
        case 6: return [.slot(1)] + key + [.binary(comparison)]
        default: return subject + key + [.binary(comparison)]
        }
    }

    private func randomRow(_ rng: inout Seeded) -> Value {
        func value() -> Value {
            Bool.random(using: &rng) ? .int(Int.random(in: -1...2, using: &rng)) : KernelConditionScanTests.samples.randomElement(using: &rng) ?? .null
        }
        switch Int.random(in: 0..<8, using: &rng) {
        case 0: return value()
        case 1: return .record(["b": value(), "a": value()])
        case 2: return .record(["extra": .int(1), "a": value(), "b": value(), "c": value()])
        default: return .record(["a": value(), "b": value(), "c": value()])
        }
    }

    func testRandomConditionsMatchTheGeneralKernel() throws {
        var rng = Seeded(state: 25_12_2026)
        for round in 0..<3_000 {
            let left = randomCondition(&rng, depth: 2), right = randomCondition(&rng, depth: 2)
            let body = joined(Bool.random(using: &rng) ? .and : .or, left, right)
            let op = KernelConditionScanTests.searches.randomElement(using: &rng) ?? .filter
            let kernels = try pair(op, body, speculate: Bool.random(using: &rng))
            for _ in 0..<4 {
                let rows = Value.list((0..<Int.random(in: 0...12, using: &rng)).map { _ in randomRow(&rng) })
                func value() -> Value { KernelConditionScanTests.samples.randomElement(using: &rng) ?? .null }
                let slots = [rows, value(), .record(["a": value()])]
                check(kernels, slots, locals: [Bool.random(using: &rng) ? value() : .record(["b": value()])], "round \(round) \(op) \(body) \(slots)")
            }
        }
    }

    func testEveryPairOfPartsMatchesTheGeneralKernel() throws {
        let samples = KernelConditionScanTests.samples
        let field: [Instr] = [.localField(1, LoomFieldSite.make("a"))], other: [Instr] = [.localField(1, LoomFieldSite.make("b"))]
        var parts: [[Instr]] = []
        for comparison in KernelConditionScanTests.comparisons { parts.append(field + [.slot(1), .binary(comparison)]) }
        parts.append(other)
        parts.append(other + [.unary(.not)])
        parts.append(field + [.slot(1), .call(.contains, 2)])
        parts.append([.slot(1)] + field + [.call(.contains, 2), .unary(.not)])
        parts.append([.slot(1), .slot(2), .binary(.eq)])
        let rows = samples.enumerated().map { at, value in Value.record(["a": value, "b": samples[samples.count - 1 - at]]) }
        let mixed = samples.enumerated().map { at, value -> Value in at % 2 == 0 ? .record(["a": value]) : .record(["b": .int(at), "a": value]) }
        let lists: [Value] = [.list(rows), .list(mixed + [.null, .int(4), .string("text"), .list([.int(1)])]), .list([]), .null, .int(3), .string("rows"), .record(["a": .int(1)])]
        for op in KernelConditionScanTests.searches {
            for first in parts {
                for second in parts {
                    for connective in [BinaryOp.and, .or] {
                        let kernels = try pair(op, second == other ? first + second + [.binary(connective)] : joined(connective, first, second))
                        for key in samples {
                            check(kernels, [lists[0], key, .int(1)], "\(op) \(first) \(connective) \(second) \(key)")
                        }
                        for list in lists.dropFirst() {
                            check(kernels, [list, .int(1), .int(1)], "\(op) \(first) \(connective) \(second) \(list)")
                        }
                    }
                }
            }
        }
    }

    func testSingleOrderingsAndMembershipMatchTheGeneralKernel() throws {
        let samples = KernelConditionScanTests.samples
        let subjects: [([Instr], Value)] = [
            ([.local(1)], .list(samples)), ([.localField(1, LoomFieldSite.make("a"))], .list(samples.map { .record(["a": $0]) })),
        ]
        for op in KernelConditionScanTests.searches {
            for (subject, rows) in subjects {
                for speculate in [true, false] {
                    let key: [Instr] = [.slot(1)]
                    var tails: [[Instr]] = [BinaryOp.lt, .le, .gt, .ge].map { [.binary($0)] }
                    tails.append([.call(.contains, 2)])
                    tails.append([.call(.contains, 2), .unary(.not)])
                    let bodies: [[Instr]] = tails.map { subject + key + $0 } + tails.map { key + subject + $0 }
                    for body in bodies {
                        let kernels = try pair(op, body, speculate: speculate)
                        for value in samples { check(kernels, [rows, value], "\(op) \(body) \(value) speculate \(speculate)") }
                    }
                }
            }
        }
    }

    func testScansChargeOnlyTheRowsAndPartsTheyVisit() throws {
        let long = KernelConditionScanTests.long
        let a: [Instr] = [.localField(1, LoomFieldSite.make("a"))], b: [Instr] = [.localField(1, LoomFieldSite.make("b"))]
        let rows = (0..<10).map { Value.record(["a": .int($0), "b": .string(long)]) }
        let compared = joined(.and, a + [.slot(1), .binary(.ge)], b + [.push(.string(long)), .binary(.eq)])
        let (find, _, program) = try pair(.findIndex, compared)
        for (key, passed, found) in [(0, 0, 0), (9, 9, 9), (10, 10, -1)] {
            var steps = 0
            XCTAssertEqual(find.run([.list(rows), .int(key)], ValueBuffer([.null]), nil, program, &steps), .int(found))
            XCTAssertEqual(steps, find.baseCost + 11 * passed + (found >= 0 ? 4 : 0))
        }
        for (connective, hits, charged) in [(BinaryOp.and, 7, 7), (.or, 10, 3)] {
            let compared = a + [.push(.int(3)), .binary(.ge)]
            for (body, cost) in [(joined(connective, compared, b), 9), (compared + b + [.binary(connective)], 8)] {
                let (count, _, program) = try pair(.count, body)
                var steps = 0
                XCTAssertEqual(count.run([.list(rows)], ValueBuffer([.null]), nil, program, &steps), .int(hits))
                XCTAssertEqual(steps, count.baseCost + 10 * cost + 2 * charged)
            }
        }
        let (negated, _, negatedProgram) = try pair(.count, joined(.or, b, a) + [.unary(.not)])
        var steps = 0
        XCTAssertEqual(negated.run([.list(rows)], ValueBuffer([.null]), nil, negatedProgram, &steps), .int(0))
        XCTAssertEqual(steps, negated.baseCost + 80)
    }

    func testDocumentExpressionsUseTheScans() throws {
        let source = """
        state peers = []
        state hidden = []
        state query = ""
        state from = 2
        state out = 0
        on scans() {
            out = [filter(peers, p => p.kind == "chat" && p.on),
                   filter(peers, p => query == "" || contains(p.title, query)),
                   filter(hidden, id => !contains(["a", "b"], id)),
                   filter(peers, p => p.on && !contains(hidden, p.id)),
                   count(peers, p => p.unread > 0),
                   any(peers, p => (p.unread >= from || p.on) && !(p.kind == "chat")),
                   map(peers, p => count(peers, q => q.unread > p.unread && q.id != p.id))]
        }
        VStack { Text("scan") }
        """
        let document = try LoomCompiler.compile(source)
        let peers = Value.list([
            .record(["id": .string("a"), "kind": .string("chat"), "title": .string("One"), "on": .bool(true), "unread": .int(0)]),
            .record(["id": .string("b"), "kind": .string("user"), "title": .string("Two"), "on": .bool(false), "unread": .int(5)]),
            .record(["id": .string("c"), "kind": .string("chat"), "title": .string("Three"), "on": .bool(false), "unread": .int(1)]),
        ])
        let index = try XCTUnwrap(document.exprs.indices.first { index in
            document.exprs[index].code.contains { if case .makeList(7) = $0 { return true } else { return false } }
        })
        let kernel = try XCTUnwrap(Kernel.build(index, document.exprs))
        XCTAssertEqual(scans(kernel), 7)
        for query in ["", "T", "none"] {
            let slots = [peers, .list([.string("a"), .string("c")]), .string(query), .int(2), .int(0)]
            var steps = 0
            let result = try XCTUnwrap(kernel.run(slots, ValueBuffer([]), nil, document.exprs, &steps))
            XCTAssertEqual(result, VM.eval(document.exprs[index], slots: slots, locals: [], env: nil, program: document.exprs))
            guard case let .list(parts) = result, case let .list(all) = peers else { return XCTFail("no list") }
            XCTAssertEqual(parts[0], .list([all[0]]))
            XCTAssertEqual(parts[1], .list(query == "" ? all : query == "T" ? [all[1], all[2]] : []))
            XCTAssertEqual(parts[2], .list([.string("c")]))
            XCTAssertEqual(parts[3], .list([]))
            XCTAssertEqual(parts[4], .int(2))
            XCTAssertEqual(parts[5], .bool(true))
            XCTAssertEqual(parts[6], .list([.int(2), .int(0), .int(1)]))
        }
    }

    func testOtherConditionsKeepTheLoop() throws {
        let a: [Instr] = [.localField(1, LoomFieldSite.make("a"))], b: [Instr] = [.localField(1, LoomFieldSite.make("b"))]
        let equal = a + [.slot(1), .binary(.eq)]
        let deep = (0..<KCondition.termLimit).reduce(equal) { body, _ in joined(.and, body, b) }
        let others: [[Instr]] = [
            a + b + [.binary(.eq)], b + [.push(.int(1)), .binary(.add)], [.push(.bool(true))], [.push(.int(1)), .push(.int(2)), .binary(.lt)], [.local(2)],
            [.push(.int(1)), .slot(1), .makeList(2)] + a + [.call(.contains, 2)], [.push(.list([])), .makeList(1)] + a + [.call(.contains, 2)],
            a + b + [.call(.contains, 2)], [.slot(1), .slot(1), .call(.contains, 2)],
        ]
        var bodies: [[Instr]] = others.map { joined(.and, equal, $0) }
        bodies.append(joined(.coalesce, equal, b))
        bodies.append(deep)
        bodies.append(a + equal + [.binary(.and)])
        bodies.append(equal + [.push(.bool(true)), .binary(.and)])
        for body in bodies {
            let program = [Expr(code: [.slot(0), .each(.count, 1, 1)]), Expr(code: body)]
            let kernel = try XCTUnwrap(Kernel.build(0, program, speculate: false))
            XCTAssertEqual(scans(kernel), 0, "\(body)")
        }
        let range = [Expr(code: [.push(.int(4)), .call(.range, 1), .each(.count, 1, 1)]), Expr(code: joined(.and, equal, b))]
        XCTAssertEqual(scans(try XCTUnwrap(Kernel.build(0, range))), 0)
        for op in EachOp.allCases where !KernelConditionScanTests.searches.contains(op) && op != .groupBy && op != .reduce {
            let program = [Expr(code: [.slot(0), .each(op, 1, 1)]), Expr(code: joined(.and, equal, b))]
            XCTAssertEqual(scans(try XCTUnwrap(Kernel.build(0, program, speculate: false))), 0, "\(op)")
        }
    }

    func testConditionBytecodeIsValidated() {
        func builds(_ condition: KCondition, _ op: KOp = .scanRowsS, at index: Int32 = 0, list: Int32 = 0) -> Bool {
            Kernel(code: [KI(op: op, d: 0, a: list, b: index), KI(op: .ret)], consts: [], names: ["a"], caches: 2, shapes: [], operands: [], conditions: [condition],
                   callees: [], sInit: [.null], values: 1, lists: 1, result: 0, baseCost: 1, usesEnvironment: false) != nil
        }
        func condition(_ terms: [KCondition.Term], _ op: EachOp = .any, cost: Int = 5) -> KCondition { KCondition(op: op, rowCost: cost, terms: terms) }
        let field = KCondition.Term(test: .equal, subject: .field)
        for op in EachOp.allCases {
            XCTAssertEqual(builds(condition([field], op), .scanRowsV), op == .find || op == .filter)
            XCTAssertEqual(builds(condition([field], op), .scanRowsS), [.findIndex, .any, .all, .count].contains(op))
        }
        XCTAssertFalse(builds(condition([field]), at: 1))
        XCTAssertFalse(builds(condition([field]), at: -1))
        XCTAssertFalse(builds(condition([field]), list: 1))
        XCTAssertFalse(builds(condition([])))
        XCTAssertFalse(builds(condition([field], cost: 0)))
        XCTAssertFalse(builds(condition([field], cost: .max)))
        XCTAssertTrue(builds(condition(Array(repeating: field, count: KCondition.termLimit))))
        XCTAssertFalse(builds(condition(Array(repeating: field, count: KCondition.termLimit + 1))))
        let broken: [(inout KCondition.Term) -> Void] = [
            { $0.key = 1 }, { $0.key = -2 }, { $0.cache = 1 }, { $0.cache = -1 }, { $0.cache = .max }, { $0.name = 1 }, { $0.name = -1 }, { $0.whenTrue = 0 }, { $0.whenFalse = 0 }, { $0.whenTrue = 2 }, { $0.whenFalse = -3 },
            { $0.subject = .fixed; $0.fixed = 1 }, { $0.subject = .fixed; $0.fixed = -2 },
        ]
        for change in broken {
            var term = field
            change(&term)
            XCTAssertFalse(builds(condition([term, field])), "\(term)")
        }
        var leading = field
        leading.whenTrue = 1
        XCTAssertTrue(builds(condition([leading, field])))
        XCTAssertFalse(builds(condition([field, leading])))
    }
}

private extension Instr {
    var isPush: Bool {
        if case .push = self { return true }
        return false
    }
}
