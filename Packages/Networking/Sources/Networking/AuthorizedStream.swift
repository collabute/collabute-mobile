import Foundation

/// Opens a streaming request (server-sent events) with the bearer token. A 401
/// asks the session owner once, as `APIClient` does, and retries with the
/// fresh token, so a long-lived stream client refreshes or prompts sign-in
/// instead of failing straight to `.unauthorized`. Any other status is
/// returned for the caller to map.
public func openAuthorizedStream(
    session: URLSession,
    tokenProvider: TokenProvider,
    unauthorizedHandler: UnauthorizedHandler?,
    makeRequest: (_ token: String) throws -> URLRequest
) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
    guard var token = await tokenProvider() else { throw APIError.unauthorized }
    var triedRefresh = false
    while true {
        let (bytes, response) = try await session.bytes(for: makeRequest(token))
        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: 0, message: "Missing HTTP response")
        }
        guard http.statusCode == 401, !triedRefresh, let unauthorizedHandler else { return (bytes, http) }
        triedRefresh = true
        bytes.task.cancel()
        switch await unauthorizedHandler(token) {
        case .refreshed(let fresh):
            token = fresh
        case .rejected:
            throw APIError.unauthorized
        case .unavailable:
            throw APIError.transport("session refresh unavailable")
        }
    }
}
