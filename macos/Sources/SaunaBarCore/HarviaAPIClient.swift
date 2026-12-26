import Foundation

public enum HarviaAPIError: LocalizedError, Sendable {
    case notAuthenticated
    case unauthorized
    case discoveryFailed(String)
    case graphQLError(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Not signed in to MyHarvia."
        case .unauthorized: return "MyHarvia session expired or unauthorized."
        case .discoveryFailed(let msg): return "Endpoint discovery failed: \(msg)"
        case .graphQLError(let msg): return "MyHarvia API error: \(msg)"
        case .networkError(let msg): return "Network error: \(msg)"
        }
    }
}

/// Actor managing endpoint discovery, Cognito tokens, and AppSync GraphQL calls to `prod.myharvia-cloud.net`.
public actor HarviaAPIClient {
    public static let baseURL = "https://prod.myharvia-cloud.net"
    public static let region = "eu-west-1"

    private let session: URLSession
    private var endpoints: HarviaEndpoints?
    private var credentials: StoredCredentials?
    private var tokens: CognitoTokens?
    private var userDetails: HarviaUserDetails?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Discovery & Auth

    public func discoverEndpoints() async throws -> HarviaEndpoints {
        if let endpoints { return endpoints }

        async let users = fetchEndpointJSON("users")
        async let device = fetchEndpointJSON("device")
        async let events = fetchEndpointJSON("events")
        async let data = fetchEndpointJSON("data")

        let (u, d, e, da) = try await (users, device, events, data)

        guard let usersURL = u["endpoint"] as? String,
              let userPoolId = u["userPoolId"] as? String,
              let clientId = u["clientId"] as? String,
              let deviceURL = d["endpoint"] as? String,
              let eventsURL = e["endpoint"] as? String,
              let dataURL = da["endpoint"] as? String
        else {
            throw HarviaAPIError.discoveryFailed("Incomplete endpoint metadata from Harvia cloud")
        }

        let resolved = HarviaEndpoints(
            usersGraphQL: usersURL,
            deviceGraphQL: deviceURL,
            eventsGraphQL: eventsURL,
            dataGraphQL: dataURL,
            userPoolId: userPoolId,
            clientId: clientId
        )
        self.endpoints = resolved
        return resolved
    }

    @discardableResult
    public func signIn(email: String, password: String, refreshToken: String? = nil) async throws -> CognitoTokens {
        let ep = try await discoverEndpoints()
        let cognito = CognitoSRPClient(
            region: Self.region,
            userPoolId: ep.userPoolId,
            clientId: ep.clientId,
            session: session
        )

        let newTokens: CognitoTokens
        if let refreshToken, !refreshToken.isEmpty {
            do {
                newTokens = try await cognito.refreshTokens(refreshToken: refreshToken)
            } catch {
                newTokens = try await cognito.authenticate(username: email, password: password)
            }
        } else {
            newTokens = try await cognito.authenticate(username: email, password: password)
        }

        self.credentials = StoredCredentials(email: email, password: password, refreshToken: newTokens.refreshToken)
        self.tokens = newTokens
        self.userDetails = nil
        return newTokens
    }

    public func signOut() {
        self.credentials = nil
        self.tokens = nil
        self.userDetails = nil
    }

    public func invalidateTokens() {
        self.tokens = nil
    }

    public func currentIDToken() async throws -> String {
        if let existing = tokens, !JWTInspector.isExpiringSoon(existing.idToken) {
            return existing.idToken
        }
        guard let creds = credentials else {
            throw HarviaAPIError.notAuthenticated
        }
        let refreshed = try await signIn(
            email: creds.email,
            password: creds.password,
            refreshToken: tokens?.refreshToken ?? creds.refreshToken
        )
        return refreshed.idToken
    }

    public func currentRefreshToken() -> String? {
        tokens?.refreshToken ?? credentials?.refreshToken
    }

    public func websocketURL(for service: String) async throws -> (url: URL, host: String) {
        let ep = try await discoverEndpoints()
        guard let info = ep.websocketInfo(for: service) else {
            throw HarviaAPIError.discoveryFailed("Invalid WebSocket URL for \(service)")
        }
        let idToken = try await currentIDToken()
        let headerObj: [String: String] = [
            "Authorization": idToken,
            "host": info.host,
        ]
        let headerData = try JSONSerialization.data(withJSONObject: headerObj)
        let headerB64 = headerData.base64EncodedString()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encodedHeader = headerB64.addingPercentEncoding(withAllowedCharacters: allowed) ?? headerB64
        guard let url = URL(string: "\(info.wssURL)?header=\(encodedHeader)&payload=e30=") else {
            throw HarviaAPIError.discoveryFailed("Failed to build WebSocket URL")
        }
        return (url, info.host)
    }

    // MARK: - GraphQL Operations

    public func getUserDetails() async throws -> HarviaUserDetails {
        if let userDetails { return userDetails }
        let query = """
        query Query {
          getCurrentUserDetails {
            email
            organizationId
            given_name
            family_name
            __typename
          }
        }
        """
        let data = try await graphQL(service: "users", operationName: "Query", query: query)
        guard let details = data["getCurrentUserDetails"] as? [String: Any],
              let email = details["email"] as? String,
              let orgId = details["organizationId"] as? String
        else {
            throw HarviaAPIError.graphQLError("Missing user details")
        }
        let user = HarviaUserDetails(
            email: email,
            organizationId: orgId,
            givenName: details["given_name"] as? String,
            familyName: details["family_name"] as? String
        )
        self.userDetails = user
        return user
    }

    public func getDeviceIDs() async throws -> [String] {
        let query = "query Query {\n  getDeviceTree\n}\n"
        let data = try await graphQL(service: "device", operationName: "Query", query: query)
        guard let treeJSONString = data["getDeviceTree"] as? String,
              let treeData = treeJSONString.data(using: .utf8),
              let tree = try? JSONSerialization.jsonObject(with: treeData) as? [[String: Any]]
        else {
            return []
        }

        var ids: [String] = []
        if let first = tree.first, let children = first["c"] as? [[String: Any]] {
            for entry in children {
                if let info = entry["i"] as? [String: Any], let name = info["name"] as? String {
                    ids.append(name)
                } else if let devId = entry["deviceId"] as? String {
                    ids.append(devId)
                }
            }
        }
        if !ids.isEmpty { return ids }

        // Defensive walk fallback matching ha-harvia-sauna
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let devId = dict["deviceId"] as? String, !ids.contains(devId) {
                    ids.append(devId)
                }
                if let name = dict["name"] as? String, name.contains("-"), !ids.contains(name) {
                    ids.append(name)
                }
                for val in dict.values { walk(val) }
            } else if let arr = node as? [Any] {
                for item in arr { walk(item) }
            }
        }
        walk(tree)
        return ids
    }

    public func getDeviceState(deviceId: String) async throws -> [String: Any] {
        let query = """
        query Query($deviceId: ID!) {
          getDeviceState(deviceId: $deviceId) {
            desired
            reported
            timestamp
            __typename
          }
        }
        """
        let data = try await graphQL(
            service: "device",
            operationName: "Query",
            query: query,
            variables: ["deviceId": deviceId]
        )
        guard let stateObj = data["getDeviceState"] as? [String: Any],
              let reportedStr = stateObj["reported"] as? String,
              let reportedData = reportedStr.data(using: .utf8),
              let reported = try? JSONSerialization.jsonObject(with: reportedData) as? [String: Any]
        else {
            return [:]
        }
        return reported
    }

    public func getLatestTelemetry(deviceId: String) async throws -> [String: Any] {
        let query = """
        query Query($deviceId: String!) {
          getLatestData(deviceId: $deviceId) {
            deviceId
            timestamp
            sessionId
            type
            data
            __typename
          }
        }
        """
        let data = try await graphQL(
            service: "data",
            operationName: "Query",
            query: query,
            variables: ["deviceId": deviceId]
        )
        guard let latest = data["getLatestData"] as? [String: Any],
              let dataStr = latest["data"] as? String,
              let rawData = dataStr.data(using: .utf8),
              var parsed = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        else {
            return [:]
        }
        if let ts = latest["timestamp"] { parsed["timestamp"] = ts }
        if let type = latest["type"] { parsed["type"] = type }
        return parsed
    }

    public func requestStateChange(deviceId: String, payload: [String: Any]) async throws {
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw HarviaAPIError.graphQLError("Could not encode payload")
        }
        let query = """
        mutation Mutation($deviceId: ID!, $state: AWSJSON!, $getFullState: Boolean) {
          requestStateChange(deviceId: $deviceId, state: $state, getFullState: $getFullState)
        }
        """
        _ = try await graphQL(
            service: "device",
            operationName: "Mutation",
            query: query,
            variables: [
                "deviceId": deviceId,
                "state": jsonString,
                "getFullState": false,
            ]
        )
    }

    // MARK: - Private HTTP Helpers

    private func fetchEndpointJSON(_ name: String) async throws -> [String: Any] {
        guard let url = URL(string: "\(Self.baseURL)/\(name)/endpoint") else {
            throw HarviaAPIError.discoveryFailed("Invalid URL for \(name)")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw HarviaAPIError.discoveryFailed("\(name) returned HTTP \(http.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HarviaAPIError.discoveryFailed("Invalid JSON from \(name)")
        }
        return json
    }

    private func graphQL(
        service: String,
        operationName: String,
        query: String,
        variables: [String: Any] = [:]
    ) async throws -> [String: Any] {
        do {
            return try await graphQLOnce(service: service, operationName: operationName, query: query, variables: variables)
        } catch HarviaAPIError.unauthorized {
            tokens = nil
            return try await graphQLOnce(service: service, operationName: operationName, query: query, variables: variables)
        }
    }

    private func graphQLOnce(
        service: String,
        operationName: String,
        query: String,
        variables: [String: Any]
    ) async throws -> [String: Any] {
        let ep = try await discoverEndpoints()
        let token = try await currentIDToken()
        guard let url = URL(string: ep.graphQLURL(for: service)) else {
            throw HarviaAPIError.discoveryFailed("Invalid GraphQL URL for \(service)")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "operationName": operationName,
            "variables": variables,
            "query": query,
        ])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw HarviaAPIError.networkError(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw HarviaAPIError.unauthorized
            }
            if !(200...299).contains(http.statusCode) {
                throw HarviaAPIError.networkError("HTTP \(http.statusCode)")
            }
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HarviaAPIError.graphQLError("Invalid JSON response")
        }
        if let errors = json["errors"] as? [[String: Any]], let first = errors.first {
            let msg = first["message"] as? String ?? "GraphQL error"
            if msg.localizedCaseInsensitiveContains("Unauthorized") {
                throw HarviaAPIError.unauthorized
            }
            throw HarviaAPIError.graphQLError(msg)
        }
        return (json["data"] as? [String: Any]) ?? [:]
    }
}
