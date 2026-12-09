import UIKit

public struct PageCacheKey: Hashable, Sendable {
    public let page: UInt32
    /// 배율을 부동소수로 비교하지 않는다. 1000배 정수로 둔다(2.0 → 2000).
    public let scaleMilli: Int
    public let revision: UInt64
    public let fontGeneration: UInt64

    public init(page: UInt32, scale: Double, revision: UInt64, fontGeneration: UInt64) {
        self.page = page
        self.scaleMilli = Int((scale * 1000).rounded())
        self.revision = revision
        self.fontGeneration = fontGeneration
    }
}

public struct PageCacheStats: Sendable {
    public let entries: Int
    public let usedBytes: Int
    public let budgetBytes: Int
    public let hits: Int
    public let misses: Int
    public let evictions: Int
    public let footprintMB: Double

    /// 로그 한 줄. 숫자가 들어간다(플레이북 7.1절).
    public var logLine: String {
        "entries=\(entries) used=\(usedBytes / 1024 / 1024)MB budget=\(budgetBytes / 1024 / 1024)MB "
        + "hit=\(hits) miss=\(misses) evict=\(evictions) footprint=\(Int(footprintMB))MB"
    }
}

/// 쪽 비트맵 LRU.
///
/// **왜 우리가 만드는가.** 엔진의 `setRasterCacheLimit`·`rasterCacheStats` 는 `native-skia`
/// 전용이고(capabilities 의 `rasterCacheControls: false`), 그 feature 는 tvOS 에서 금지다.
/// 둘을 동시에 가질 수 없으므로 캐시 관리는 우리 몫이다(설계 11.2절).
///
/// 비트맵 한 장이 수십MB 다. 쪽 수가 아니라 **바이트 예산**으로 자른다.
/// 쪽 수로 자르면 A4 한 장과 A0 한 장이 같은 비용으로 세어진다.
public final class PageBitmapLRUCache {
    /// 이 값을 넘으면 캐시를 전부 비운다. 2,097MB 종료선에서 넉넉히 떨어뜨렸다.
    public static let hardFootprintLimitBytes: UInt64 = 1_400 * 1024 * 1024
    /// 기본 비트맵 예산. 2단계 실측으로 조정한다.
    public static let defaultBudgetBytes = 192 * 1024 * 1024

    private final class Node {
        let key: PageCacheKey
        var image: UIImage
        var pageSize: CGSize
        var revision: UInt64
        var fontGeneration: UInt64
        var cost: Int
        var previous: Node?
        var next: Node?

        init(key: PageCacheKey, image: UIImage, pageSize: CGSize,
             revision: UInt64, fontGeneration: UInt64, cost: Int) {
            self.key = key
            self.image = image
            self.pageSize = pageSize
            self.revision = revision
            self.fontGeneration = fontGeneration
            self.cost = cost
        }
    }

    private let lock = NSLock()
    private var nodes: [PageCacheKey: Node] = [:]
    private var head: Node?   // 가장 최근
    private var tail: Node?   // 가장 오래된
    private var budgetBytes: Int
    private var usedBytes = 0
    private var hits = 0
    private var misses = 0
    private var evictions = 0

    public init(budgetBytes: Int = PageBitmapLRUCache.defaultBudgetBytes) {
        self.budgetBytes = max(16 * 1024 * 1024, budgetBytes)
    }

    public func setBudget(bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        budgetBytes = max(16 * 1024 * 1024, bytes)
        trimLocked(keepAtLeastOne: true)
    }

    public func lookup(_ key: PageCacheKey) -> (image: UIImage, pageSize: CGSize)? {
        lock.lock(); defer { lock.unlock() }
        guard let node = nodes[key] else { misses += 1; return nil }
        hits += 1
        moveToHeadLocked(node)
        return (node.image, node.pageSize)
    }

    public func insert(key: PageCacheKey, image: UIImage, pageSize: CGSize,
                       revision: UInt64, fontGeneration: UInt64, cost: Int) {
        // footprint 를 먼저 잰다. 자물쇠 안에서 재지 않는다(시스템 호출이다).
        let footprint = MachTaskMemory.currentFootprintBytes()

        lock.lock(); defer { lock.unlock() }
        if footprint >= Self.hardFootprintLimitBytes {
            DiagLog.warn(.storage, "footprint 상한 — 캐시 비움",
                         detail: "footprint=\(footprint / 1024 / 1024)MB "
                               + "limit=\(Self.hardFootprintLimitBytes / 1024 / 1024)MB "
                               + "entries=\(nodes.count)")
            removeAllLocked()
        }

        if let existing = nodes[key] {
            usedBytes -= existing.cost
            existing.image = image
            existing.pageSize = pageSize
            existing.revision = revision
            existing.fontGeneration = fontGeneration
            existing.cost = cost
            usedBytes += cost
            moveToHeadLocked(existing)
        } else {
            let node = Node(key: key, image: image, pageSize: pageSize,
                            revision: revision, fontGeneration: fontGeneration, cost: cost)
            nodes[key] = node
            usedBytes += cost
            insertAtHeadLocked(node)
        }
        trimLocked(keepAtLeastOne: true)
    }

    /// `(revision, fontGeneration)` 이 지금과 다른 것을 버린다.
    ///
    /// 쌍으로 보는 것이 중요하다 — **글꼴이 바뀌면 조판도 바뀐다.**
    /// 리비전만 보면 글꼴 교체 뒤에 옛 그림이 남는다(설계 5.1절).
    @discardableResult
    public func invalidateStale(revision: UInt64, fontGeneration: UInt64) -> Int {
        lock.lock(); defer { lock.unlock() }
        let stale = nodes.keys.filter {
            $0.revision != revision || $0.fontGeneration != fontGeneration
        }
        for key in stale {
            guard let node = nodes.removeValue(forKey: key) else { continue }
            usedBytes -= node.cost
            detachLocked(node)
            evictions += 1
        }
        return stale.count
    }

    public func clearAll() {
        lock.lock(); defer { lock.unlock() }
        removeAllLocked()
    }

    public func stats() -> PageCacheStats {
        let footprint = MachTaskMemory.currentFootprintMB()
        lock.lock(); defer { lock.unlock() }
        return PageCacheStats(entries: nodes.count, usedBytes: usedBytes,
                              budgetBytes: budgetBytes, hits: hits, misses: misses,
                              evictions: evictions, footprintMB: footprint)
    }

    // MARK: - 이중 연결 목록

    private func trimLocked(keepAtLeastOne: Bool) {
        while usedBytes > budgetBytes, let oldest = tail {
            // 지금 보고 있는 쪽까지 버리면 바로 다시 그려야 한다. 한 장은 남긴다.
            if keepAtLeastOne, nodes.count <= 1 { break }
            nodes.removeValue(forKey: oldest.key)
            usedBytes -= oldest.cost
            detachLocked(oldest)
            evictions += 1
        }
    }

    private func removeAllLocked() {
        evictions += nodes.count
        nodes.removeAll()
        head = nil
        tail = nil
        usedBytes = 0
    }

    private func insertAtHeadLocked(_ node: Node) {
        node.previous = nil
        node.next = head
        head?.previous = node
        head = node
        if tail == nil { tail = node }
    }

    private func detachLocked(_ node: Node) {
        let before = node.previous
        let after = node.next
        if let before { before.next = after } else { head = after }
        if let after { after.previous = before } else { tail = before }
        node.previous = nil
        node.next = nil
    }

    private func moveToHeadLocked(_ node: Node) {
        guard head !== node else { return }
        detachLocked(node)
        insertAtHeadLocked(node)
    }
}
