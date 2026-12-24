struct KCondition {
    enum Test: UInt8, CaseIterable {
        case truthy, equal, less, atMost, greater, atLeast, holds, within

        init?(_ comparison: BinaryOp, keyFirst: Bool) {
            switch comparison {
            case .eq, .ne: self = .equal
            case .lt: self = keyFirst ? .greater : .less
            case .le: self = keyFirst ? .atLeast : .atMost
            case .gt: self = keyFirst ? .less : .greater
            case .ge: self = keyFirst ? .atMost : .atLeast
            default: return nil
            }
        }

        @inline(__always)
        func orders(_ value: Value, _ key: Value) -> Bool? {
            switch value {
            case let .int(x):
                if case let .int(y) = key { return orders(x, y) }
                if case let .double(y) = key { return orders(VM.integerDoubleOrder(x, y), 0) }
            case let .double(x):
                if case let .double(y) = key {
                    switch self {
                    case .less: return x < y
                    case .atMost: return !(x > y)
                    case .greater: return x > y
                    default: return !(x < y)
                    }
                }
                if case let .int(y) = key { return orders(0, VM.integerDoubleOrder(y, x)) }
            default: break
            }
            return nil
        }

        @inline(__always)
        private func orders(_ x: Int, _ y: Int) -> Bool {
            switch self {
            case .less: return x < y
            case .atMost: return x <= y
            case .greater: return x > y
            default: return x >= y
            }
        }
    }

    enum Subject: UInt8, CaseIterable {
        case item, field, fixed
    }

    struct Term {
        var test: Test
        var subject: Subject
        var fixed: Int32 = 0
        var key: Int32 = 0
        var cache: Int32 = 0
        var name: Int32 = 0
        var chargesValue = false
        var whenTrue = KCondition.accept
        var whenFalse = KCondition.reject
    }

    static let accept: Int32 = -1
    static let reject: Int32 = -2
    static let termLimit = 32

    let op: EachOp
    let rowCost: Int
    let terms: [Term]

    var returnsValue: Bool { op == .find || op == .filter }

    func isValid(register: (Int32) -> Bool, cache: (Int32) -> Bool, name: (Int32) -> Bool) -> Bool {
        guard KFieldScan.operations.contains(op), rowCost > 0, rowCost <= VM.stepLimit, !terms.isEmpty, terms.count <= KCondition.termLimit else { return false }
        for (at, term) in terms.enumerated() {
            func leadsOn(_ next: Int32) -> Bool {
                next == KCondition.accept || next == KCondition.reject || Int(next) > at && Int(next) < terms.count
            }
            guard leadsOn(term.whenTrue), leadsOn(term.whenFalse), register(term.key) else { return false }
            switch term.subject {
            case .item: break
            case .field: guard cache(term.cache), cache(term.cache &+ 1), name(term.name) else { return false }
            case .fixed: guard register(term.fixed) else { return false }
            }
        }
        return true
    }

    @available(macOS 10.14.4, *)
    @inline(never)
    func run(_ rows: [Value], _ registers: borrowing KRegisterBuffer<Value>, _ cache: inout KRegisterBuffer<UInt64>, _ names: [String],
             _ membership: inout ListMembership, site: Int, _ steps: inout Int) -> Value? {
        let keys = registers.span, terms = terms.span
        return KFieldScan.scan(op, rowCost, rows, &steps) { at, steps in
            var next = 0
            repeat {
                let test = terms[next].test, key = Int(terms[next].key)
                var verdict = KVerdict(), place: UInt64 = 0
                switch terms[next].subject {
                case .field:
                    let slot = Int(terms[next].cache)
                    place = cache[slot]
                    var otherPlace = cache[slot + 1], swapped = false
                    if case let .record(record) = rows[at] {
                        if UInt32(truncatingIfNeeded: place >> 32) != record.shape.id {
                            swap(&place, &otherPlace)
                            swapped = true
                        }
                        let index = Int(UInt32(truncatingIfNeeded: place))
                        if UInt32(truncatingIfNeeded: place >> 32) == record.shape.id {
                            if index < record.values.count {
                                verdict = KCondition.verdict(test, record.values.span[index], keys[key], terms[next].chargesValue)
                            } else {
                                verdict.matched = KCondition.missing(test, keys[key])
                            }
                        }
                    }
                    if swapped {
                        cache[slot] = place
                        cache[slot + 1] = otherPlace
                    }
                case .item:
                    verdict = KCondition.verdict(test, rows[at], keys[key], terms[next].chargesValue)
                case .fixed:
                    verdict = KCondition.verdict(test, keys[Int(terms[next].fixed)], keys[key], terms[next].chargesValue)
                }
                steps += verdict.cost
                var accepted = verdict.matched
                if accepted == nil {
                    accepted = KCondition.accepts(terms[next], rows, at, keys[Int(terms[next].fixed)], keys[key], &place, names, &membership, site + next, &steps)
                    if terms[next].subject == .field { cache[Int(terms[next].cache)] = place }
                }
                next = Int(accepted == true ? terms[next].whenTrue : terms[next].whenFalse)
            } while next >= 0
            return next == Int(KCondition.accept)
        }
    }

    @inline(never)
    private static func verdict(_ test: Test, _ value: Value, _ key: Value, _ chargesValue: Bool) -> KVerdict {
        var verdict = KVerdict()
        switch test {
        case .truthy: verdict.matched = KFieldScan.truth(value, charged: chargesValue, &verdict.cost)
        case .equal: verdict.matched = KFieldScan.equality(value, key, &verdict.cost)
        case .less, .atMost, .greater, .atLeast: verdict.matched = test.orders(value, key)
        case .holds, .within: break
        }
        return verdict
    }

    @inline(__always)
    private static func missing(_ test: Test, _ key: Value) -> Bool? {
        switch test {
        case .truthy: return false
        case .equal: return KFieldScan.equalsNull(key)
        default: return nil
        }
    }

    @inline(never)
    private static func accepts(_ term: Term, _ rows: [Value], _ at: Int, _ fixed: Value, _ key: Value, _ cache: inout UInt64, _ names: [String],
                                _ membership: inout ListMembership, _ site: Int, _ steps: inout Int) -> Bool {
        let value: Value
        switch term.subject {
        case .item: value = rows[at]
        case .field: value = KMath.field(rows[at], &cache, names, term.name)
        case .fixed: value = fixed
        }
        switch term.test {
        case .truthy:
            if term.chargesValue { steps += VM.cost(value) }
            return value.isTruthy
        case .equal:
            steps += VM.binaryCost(.eq, value, key)
            return VM.equal(value, key)
        case .less: return compares(.lt, value, key, &steps)
        case .atMost: return compares(.le, value, key, &steps)
        case .greater: return compares(.gt, value, key, &steps)
        case .atLeast: return compares(.ge, value, key, &steps)
        case .holds: return contains(value, key, &membership, site, &steps)
        case .within: return contains(key, value, &membership, site, &steps)
        }
    }

    private static func compares(_ comparison: BinaryOp, _ value: Value, _ key: Value, _ steps: inout Int) -> Bool {
        steps += VM.binaryCost(comparison, value, key)
        return VM.binary(comparison, value, key).isTruthy
    }

    private static func contains(_ collection: Value, _ needle: Value, _ membership: inout ListMembership, _ site: Int, _ steps: inout Int) -> Bool {
        steps += VM.size(collection) + VM.size(needle)
        guard steps <= VM.stepLimit else { return false }
        if case let .string(text) = collection, case let .string(part) = needle { return LoomText.contains(text, part) }
        return (membership.lookup(collection, needle, site: site) ?? VM.contains(collection, needle)).isTruthy
    }
}

struct KVerdict {
    var matched: Bool?
    var cost = 0
}

indirect enum KRowExpression {
    case item(LoomFieldSite?)
    case fixed(Instr, LoomFieldSite?)
    case compare(BinaryOp, KRowExpression, KRowExpression)
    case contains(KRowExpression, KRowExpression)
    case not(KRowExpression)
    case both(KRowExpression, KRowExpression)
    case either(KRowExpression, KRowExpression)

    var readsItem: Bool {
        if case .item = self { return true }
        return false
    }

    var isOperand: Bool {
        switch self {
        case .item, .fixed: return true
        default: return false
        }
    }

    private var plainConstant: Value? {
        if case let .fixed(.push(value), nil) = self, !value.isCollection { return value }
        return nil
    }

    var leaves: Int {
        switch self {
        case .item, .fixed, .compare, .contains: return 1
        case let .not(inner): return inner.leaves
        case let .both(left, right), let .either(left, right): return left.leaves + right.leaves
        }
    }

    var leadsAlone: Bool {
        switch self {
        case .contains: return true
        case let .compare(comparison, left, right): return comparison != .eq && comparison != .ne && (left.readsItem || right.readsItem)
        case let .not(inner): return inner.leadsAlone
        default: return false
        }
    }

    static func cost(_ code: [Instr]) -> Int {
        code.reduce(0) { total, instruction in
            switch instruction {
            case .localField, .shortCircuit: return total + 2
            default: return total + 1
            }
        }
    }

    static func parse(_ code: [Instr], item: Int) -> KRowExpression? {
        parse(code, 0..<code.count, item)
    }

    private static func parse(_ code: [Instr], _ range: Range<Int>, _ item: Int) -> KRowExpression? {
        var stack: [KRowExpression] = []
        var at = range.lowerBound
        while at < range.upperBound {
            let instruction = code[at]
            at += 1
            switch instruction {
            case .push, .slot:
                stack.append(.fixed(instruction, nil))
            case let .local(local):
                guard Int(local) <= item else { return nil }
                stack.append(Int(local) == item ? .item(nil) : .fixed(instruction, nil))
            case let .localField(local, field):
                guard Int(local) <= item else { return nil }
                stack.append(Int(local) == item ? .item(field) : .fixed(.local(local), field))
            case let .makeList(count):
                guard Int(count) <= stack.count else { return nil }
                let items = stack.suffix(Int(count)).compactMap(\.plainConstant)
                guard items.count == Int(count) else { return nil }
                stack.removeLast(items.count)
                stack.append(.fixed(.push(.list(items)), nil))
            case let .field(field):
                switch stack.popLast() {
                case .item(nil)?: stack.append(.item(field))
                case let .fixed(start, nil)?: stack.append(.fixed(start, field))
                default: return nil
                }
            case .unary(.not):
                guard let inner = stack.popLast() else { return nil }
                stack.append(.not(inner))
            case let .binary(connective) where connective == .and || connective == .or:
                guard let right = stack.popLast(), let left = stack.popLast(), right.isOperand else { return nil }
                stack.append(connective == .and ? .both(left, right) : .either(left, right))
            case let .binary(comparison):
                guard let right = stack.popLast(), let left = stack.popLast(), right.isOperand, left.isOperand,
                      KCondition.Test(comparison, keyFirst: false) != nil else { return nil }
                stack.append(.compare(comparison, left, right))
            case .call(.contains, 2):
                guard let needle = stack.popLast(), let collection = stack.popLast(), needle.isOperand, collection.isOperand else { return nil }
                stack.append(.contains(collection, needle))
            case let .shortCircuit(op, target):
                guard op != .coalesce, Int(target) > at, Int(target) <= range.upperBound, let left = stack.popLast(),
                      let right = parse(code, at..<Int(target), item) else { return nil }
                stack.append(op == .and ? .both(left, right) : .either(left, right))
                at = Int(target)
            default:
                return nil
            }
        }
        return stack.count == 1 ? stack[0] : nil
    }
}
