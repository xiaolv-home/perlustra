import AppKit
import PerlustraCore

/// A merged range as laid out on screen (view rows).
struct MergeView: Sendable {
    var m: MergeRange
    var vr0: Int
    var vr1: Int

    var area: GridRect {
        GridRect(GridPoint(row: vr0, col: m.c0), GridPoint(row: vr1, col: m.c1))
    }
}

/// Index intervals by their first row and the furthest end seen so far. A tall merge
/// crossing the top of the viewport must still be painted. Space scales with merge count.
struct MergeIndex: Sendable {
    let entries: [MergeView]
    private let ends: [Int]

    init(_ views: [MergeView] = []) {
        entries = views.sorted { $0.vr0 < $1.vr0 }
        var end = -1
        ends = entries.map {
            end = max(end, $0.vr1); return end
        }
    }

    func candidates(_ rows: Range<Int>) -> ArraySlice<MergeView> {
        guard !rows.isEmpty, let last = ends.last, last >= rows.lowerBound else { return [] }
        let start = lowerBound { ends[$0] >= rows.lowerBound }
        let end = lowerBound { entries[$0].vr0 >= rows.upperBound }
        return entries[start..<end]
    }

    private func lowerBound(_ matches: (Int) -> Bool) -> Int {
        var lo = 0, hi = entries.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if matches(mid) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    func at(row: Int, col: Int) -> MergeView? {
        candidates(row..<(row + 1)).first { row <= $0.vr1 && $0.m.c0 <= col && col <= $0.m.c1 }
    }

    /// Only non-anchor cells in the unfiltered sheet are covered.
    func contains(_ sheetKey: Int) -> Bool {
        guard !entries.isEmpty, let merge = at(row: sheetKey / 16384, col: sheetKey % 16384) else { return false }
        return Sheet.key(merge.m.r0, merge.m.c0) != sheetKey
    }
}
