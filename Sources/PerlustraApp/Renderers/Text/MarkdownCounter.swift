import Foundation

/// Cache counts per revision. A selection change should never rescan a long document.
@MainActor
final class MarkdownCounter {
    struct Counts: Sendable, Equatable {
        var lines = 1
        var chars = 0
    }

    private var lastText: String?
    private var result: Counts?
    private var worker: Task<Void, Never>?

    func cancel() {
        worker?.cancel()
        worker = nil
        lastText = nil
        result = nil
    }

    func count(_ text: String, notify: @escaping @MainActor () -> Void) -> Counts? {
        if text == lastText { return result }
        cancel()
        lastText = text
        if text.utf8.count < 32_768 {
            result = Self.measure(text)
            return result
        }
        worker = Task.detached(priority: .utility) { [weak self] in
            guard let counts = Self.measure(text), !Task.isCancelled else { return }
            await self?.finish(counts, notify: notify)
        }
        return nil
    }

    private func finish(_ counts: Counts, notify: @MainActor () -> Void) {
        guard !Task.isCancelled else { return }
        result = counts
        worker = nil
        notify()
    }

    nonisolated static func measure(_ text: String) -> Counts? {
        var counts = Counts()
        var i = 0
        for scalar in text.unicodeScalars {
            if i & 4095 == 0 && Task.isCancelled { return nil }
            if scalar == "\n" { counts.lines += 1 }
            if !scalar.properties.isWhitespace { counts.chars += 1 }
            i += 1
        }
        return counts
    }
}
