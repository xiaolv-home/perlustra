import Foundation

/// Network boundary shared by credential lookup and URLSession redirects.
public struct AIOrigin: Equatable, Sendable {
    public let identifier: String

    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil
        else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { return nil }
        identifier = "\(scheme)://\(host):\(port)"
    }

    public static func baseURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.query == nil, url.fragment == nil, AIOrigin(url) != nil
        else { return nil }
        return url
    }

    public func permits(_ target: URL) -> Bool { AIOrigin(target) == self }
}
