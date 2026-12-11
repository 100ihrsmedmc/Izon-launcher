import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the launcher asks for a prepared folder when its owner runs a service of their own.
///
/// The launcher works without one -- Settings -> Game files -> Import takes a folder that
/// `horizon-prepare` made -- so an empty address is the ordinary case, and this is only the way to
/// point at [tools/prepare_service.py](../../../tools/prepare_service.py) when there is one.
enum PrepareService {
    /// The address a typed line names: https unless the line says otherwise, without a trailing slash.
    static func address(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let typed = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var parts = URLComponents(string: typed),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty
        else { return nil }
        while parts.path.hasSuffix("/") {
            parts.path = String(parts.path.dropLast())
        }
        return parts.url
    }

    /// `GET /health` answering `ok`.
    static func healthy(_ base: URL) async -> Bool {
        guard let url = URL(string: base.absoluteString + "/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return false }
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
    }
}
