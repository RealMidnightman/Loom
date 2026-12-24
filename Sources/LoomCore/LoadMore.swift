import LoomGeometry

extension Element {
    public func leadingScrollOffset(_ x: CGFloat) -> CGFloat {
        guard kind == .hscroll, rightToLeft, !isPager else { return x }
        return max(0, contentSize.width - frame.width) - x
    }
}

public struct LoomLoadMore: Equatable {
    public var id: String
    public var threshold: CGFloat
    public var hasMore: Bool
    public var loading: Bool
    public var token: Value

    public static let defaultThreshold: CGFloat = 1500

    public init(id: String, threshold: CGFloat = LoomLoadMore.defaultThreshold, hasMore: Bool = true, loading: Bool = false, token: Value = .null) {
        self.id = id
        self.threshold = threshold
        self.hasMore = hasMore
        self.loading = loading
        self.token = token
    }

    public init?(_ value: Value, fallbackId: String) {
        guard case let .record(r) = value else { return nil }
        if let enabled = r["enabled"], !enabled.isTruthy { return nil }
        id = r["id"]?.asString ?? fallbackId
        threshold = r["threshold"]?.asDouble.map { CGFloat($0) } ?? LoomLoadMore.defaultThreshold
        hasMore = r["hasMore"]?.isTruthy ?? true
        loading = r["loading"]?.isTruthy ?? false
        token = r["token"] ?? .null
    }
}

public struct LoomLoadMoreGate {
    private var inFlight: Value?
    private var sawLoading = false

    public init() {}

    public var isInFlight: Bool { inFlight != nil }

    public mutating func fire(_ pager: LoomLoadMore, remaining: CGFloat) -> Bool {
        if pager.loading {
            sawLoading = true
            return false
        }
        if sawLoading {
            sawLoading = false
            inFlight = nil
        }
        if let token = inFlight {
            guard token != pager.token else { return false }
            inFlight = nil
        }
        guard pager.hasMore, remaining <= pager.threshold else { return false }
        inFlight = pager.token
        return true
    }

    fileprivate mutating func fireShared(_ pager: LoomLoadMore, remaining: CGFloat, sectionTokenChanged: Bool) -> Bool {
        if sectionTokenChanged {
            inFlight = nil
        } else if !pager.loading, !sawLoading, case let .list(before)? = inFlight, case let .list(after) = pager.token {
            if before == after { return false }
            if distinct(before) == distinct(after) {
                inFlight = pager.token
                return false
            }
        }
        return fire(pager, remaining: remaining)
    }

    private func distinct(_ tokens: [Value]) -> [Value] {
        var seen: Set<Value> = []
        return tokens.filter { seen.insert($0).inserted }
    }
}

public final class LoomLoadMoreTracker {
    private final class Scroll {
        weak var element: Element?
        var gate: LoomLoadMoreGate

        init(_ element: Element, gate: LoomLoadMoreGate) {
            self.element = element
            self.gate = gate
        }
    }

    private final class Target {
        weak var element: Element?
        let scroll: Scroll
        var token: Value?

        init(element: Element, scroll: Scroll) {
            self.element = element
            self.scroll = scroll
        }
    }

    private struct Group {
        let id: String?
        var pager: LoomLoadMore
        var tokens: [Value]
        var tokenChanged: Bool
    }

    private var gates: [String: LoomLoadMoreGate] = [:]
    private var scrolls: [Scroll] = []
    private var targets: [Target] = []
    private var generation = -1

    public init() {}

    public func check(_ runtime: LoomRuntime, scrolled: Element? = nil, request: (String) -> Void) {
        guard runtime.hasLoadMore else { return }
        if generation != runtime.scrollTargetGeneration {
            find(below: runtime.root)
            generation = runtime.scrollTargetGeneration
        }
        for scroll in scrolls {
            guard let element = scroll.element else { continue }
            if let scrolled, element !== scrolled { continue }
            let remaining = element.kind == .hscroll
                ? element.contentSize.width - element.leadingScrollOffset(element.scrollOffset.x) - element.frame.width
                : element.contentSize.height - element.contentInsetBottom - element.scrollOffset.y - element.frame.height
            var groups: [Group] = []
            for target in targets where target.scroll === scroll {
                guard let e = target.element else { continue }
                guard var pager = LoomLoadMore(e.style.loadMore, fallbackId: "list") else {
                    target.token = nil
                    continue
                }
                var id: String?
                if case let .record(r) = e.style.loadMore { id = r["id"]?.asString }
                var tokenChanged = false
                let isHidden = hidden(e)
                if isHidden { pager.hasMore = false }
                let token: Value
                if isHidden, let previous = target.token {
                    token = previous
                } else {
                    token = pager.token
                    if target.token != token {
                        tokenChanged = target.token != nil
                        target.token = token
                    }
                }
                if let index = groups.firstIndex(where: { $0.id == id }) {
                    let first = groups[index].pager
                    pager.threshold = max(first.hasMore ? first.threshold : 0, pager.hasMore ? pager.threshold : 0)
                    pager.hasMore = pager.hasMore || first.hasMore
                    pager.loading = pager.loading || first.loading
                    groups[index].pager = pager
                    groups[index].tokens.append(token)
                    groups[index].tokenChanged = groups[index].tokenChanged || tokenChanged
                } else {
                    groups.append(Group(id: id, pager: pager, tokens: [token], tokenChanged: tokenChanged))
                }
            }
            for group in groups {
                var pager = group.pager
                pager.token = .list(group.tokens)
                var gate = group.id.map { gates[$0] ?? LoomLoadMoreGate() } ?? scroll.gate
                let fire = gate.fireShared(pager, remaining: remaining, sectionTokenChanged: group.tokenChanged)
                if let id = group.id { gates[id] = gate } else { scroll.gate = gate }
                if fire { request(pager.id) }
            }
        }
    }

    private func find(below root: Element) {
        let previous = scrolls
        var previousTargets: [ObjectIdentifier: Target] = [:]
        for target in targets {
            if let element = target.element { previousTargets[ObjectIdentifier(element)] = target }
        }
        var found: [(element: Element, scroll: Element)] = []
        var used: [Element] = []
        func visit(_ e: Element, vertical: Element?, nearest: Element?) {
            let vertical = e.kind == .scroll ? e : vertical
            let nearest = e.kind.isScroll && !e.isPager ? e : nearest
            let runsAlongX = e.kind == .hscroll || e.kind == .hlist || e.kind == .hstack
            if let scroll = runsAlongX ? nearest : vertical ?? nearest, e.style.loadMore != .null {
                found.append((e, scroll))
                if !used.contains(where: { $0 === scroll }) { used.append(scroll) }
            }
            for child in e.children { visit(child, vertical: vertical, nearest: nearest) }
        }
        visit(root, vertical: nil, nearest: nil)
        scrolls = used.enumerated().map { index, scroll in
            if let kept = previous.first(where: { $0.element === scroll }) { return kept }
            guard previous.indices.contains(index) else { return Scroll(scroll, gate: LoomLoadMoreGate()) }
            let replaced = previous[index]
            let isGone = replaced.element.map { old in !used.contains { $0 === old } } ?? true
            return Scroll(scroll, gate: isGone ? replaced.gate : LoomLoadMoreGate())
        }
        targets = found.compactMap { target in
            guard let scroll = scrolls.first(where: { $0.element === target.scroll }) else { return nil }
            if let kept = previousTargets[ObjectIdentifier(target.element)], kept.element === target.element, kept.scroll === scroll {
                return kept
            }
            return Target(element: target.element, scroll: scroll)
        }
    }

    private func hidden(_ e: Element) -> Bool {
        var current: Element? = e
        while let element = current {
            if element.style.hidden { return true }
            current = element.parent
        }
        return e.isInactiveAlternative || e.hiddenPage != nil
    }
}
