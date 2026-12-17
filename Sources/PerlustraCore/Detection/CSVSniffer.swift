import Foundation

public enum CSVSniffer {
    /// Guesses a delimiter when several lines have the same, non-zero count of it.
    public static func sniffDelimiter(_ text: String) -> UInt8? {
        // Count fields outside quotes, including on CRLF files. The final sampled
        // record can be incomplete when text was read from a bounded prefix.
        for delimiter in [UInt8(9), 44, 59, 124] where text.utf8.contains(delimiter) {
            var parser = CSVParser(delimiter: delimiter)
            var rows = parser.feed(Data(text.utf8))
            if let last = parser.finish() { rows.append(last) }
            let sample = Array(rows.lazy.filter { $0.count > 1 || $0.first != "" }.prefix(20))
            guard let width = sample.first?.count, width > 1, sample.count >= 2 else { continue }
            let complete = sample.count > 2 ? sample.dropLast() : sample[...]
            if complete.allSatisfy({ $0.count == width }) { return delimiter }
        }
        return nil
    }
}
