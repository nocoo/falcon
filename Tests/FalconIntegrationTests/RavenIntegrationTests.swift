import Foundation
import Testing

@testable import FalconCore

private let ravenInput = Data(
    #"""
    { "model":"microsoft-decision-1", "state":{"input":123456789012345678901234567890},
      "questions":{"c":{"type":"choice","criteria":{"test":"Test","merge":"Merge"}},
      "n":{"type":"noul"},"s":{"type":"score","criteria":["low","high"]}} }
    """#.utf8)

private let ravenAnswer = Data(
    #"""
    {"answers":{"c":{"type":"choice","choice":"test","probabilities":{"test":0.8,"merge":0.2}},
    "n":{"type":"noul","noul":0.1},"s":{"type":"score","score":0.4,"probabilities":{"0":0.6,"1":0.4}}}}
    """#.utf8)

private let ravenCatalog = Data(
    #"{"object":"list","data":[{"id":"microsoft-decision-1","supported_endpoints":["/v1/systemone"]}]}"#.utf8)

private func ravenSource(_ fixture: ProxyFixture) async throws -> IssuedSourceKey {
    var profile = UpstreamProfile(name: "Raven", baseURL: "https://raven.invalid", defaultModel: "microsoft-decision-1")
    profile.provider = .raven
    let saved = try await fixture.configuration.saveProfile(profile, apiKey: "synthetic-raven-key")
    try await fixture.configuration.selectProfile(saved.id)
    return try await fixture.configuration.createSource(name: "Raven agent", profileID: saved.id)
}

@Test func ravenNativeHTTPPreservesBodiesAndExistingPresentation() async throws {
    let transport: UpstreamHTTPClient.Transport = { request in
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-raven-key")
        let isModels = request.httpMethod == "GET"
        if !isModels { #expect(request.httpBody == ravenInput) }
        let body = isModels ? ravenCatalog : ravenAnswer
        return (
            body,
            HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
            )!
        )
    }
    try await withFixture(upstreamTransport: transport) { fixture in
        let issued = try await ravenSource(fixture)
        let unauthenticated = try await send(fixture, path: "v1/models", method: "GET", token: nil)
        #expect(unauthenticated.status == 401)
        let models = try await send(fixture, path: "v1/models", method: "GET", token: issued.token)
        #expect(models.status == 200)
        #expect(models.body == ravenCatalog)
        #expect(try await fixture.store.requests().isEmpty)
        let reply = try await send(fixture, path: "v1/systemone", body: ravenInput, token: issued.token)
        #expect(reply.status == 200)
        #expect(reply.body == ravenAnswer)
        let summary = try #require(await fixture.store.requests().first)
        #expect(summary.status == .succeeded)
        #expect(summary.upstreamProvider == .raven)
        #expect(summary.requestedModel == "microsoft-decision-1")
        #expect(summary.resolvedModel == nil)
        #expect(summary.inputTokens == nil && summary.outputTokens == nil)
        let detail = try #require(await fixture.store.detail(id: summary.id))
        #expect(detail.receivedRequest == ravenInput && detail.effectiveRequest == ravenInput)
        #expect(detail.upstreamResponse == ravenAnswer)
        let presentation = DecisionPresentation(detail: detail)
        let choice = try #require(presentation.questions.first { $0.id == "c" })
        #expect(choice.result == "test" && choice.confidence == nil)
        #expect(choice.options.first { $0.id == "test" }?.probability == 0.8)
        #expect(presentation.questions.first { $0.id == "n" }?.yesProbability == 0.1)
        #expect(presentation.questions.first { $0.id == "s" }?.score == 0.4)
        #expect(await fixture.calls.count == 2)
    }
}

@Test(arguments: [
    #"{"error":{"code":"synthetic_error"}}"#, #"{"answers":{"c":{"type":"refusal"}}}"#,
    #"{"answers":{"c":{"type":"choice","confidence":2}}}"#,
]) func ravenSuccessfulHTTPFailuresRemainRawAndAreNotShownAsResults(body: String) async throws {
    let response = Data(body.utf8)
    let transport: UpstreamHTTPClient.Transport = { request in
        (response, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    try await withFixture(upstreamTransport: transport) { fixture in
        let issued = try await ravenSource(fixture)
        let reply = try await send(fixture, path: "v1/systemone", body: ravenInput, token: issued.token)
        #expect(reply.status == 200 && reply.body == response)
        #expect(reply.response.value(forHTTPHeaderField: "X-Falcon-Error-Origin") == "upstream")
        let summary = try #require(await fixture.store.requests().first)
        #expect(summary.status == (body.contains("confidence") ? .invalidResponse : .upstreamError))
        #expect(summary.httpStatus == 200)
        let detail = try #require(await fixture.store.detail(id: summary.id))
        #expect(detail.upstreamResponse == response)
        #expect(DecisionPresentation(detail: detail).questions.allSatisfy { $0.result == nil })
        #expect(await fixture.calls.count == 1)
    }
}

@Test(arguments: [#"{"answers":{"q":{"type":"refusal"}}}"#, #"{"answers":{"q":{"type":"noul"}}}"#])
func ravenMCPMarksHTTP200UnusableResultsAsErrors(body: String) async throws {
    let payload = Data(body.utf8)
    let transport: UpstreamHTTPClient.Transport = { request in
        (payload, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    try await withFixture(upstreamTransport: transport) { fixture in
        let issued = try await ravenSource(fixture)
        let input = Data(
            #"""
            {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"jev_decide",
            "arguments":{"state":"synthetic","questions":{"q":{"type":"noul"}}}}}
            """#.utf8)
        let reply = try await send(
            fixture, path: "mcp", body: input, token: issued.token,
            headers: ["Accept": "application/json, text/event-stream", "MCP-Protocol-Version": "2025-11-25"])
        let root = try JSONValue.decode(reply.body)
        #expect(root["result"]?["isError"]?.boolValue == true)
        let error = try #require(root["result"]?["structuredContent"]?["error"])
        #expect(error["origin"]?.stringValue == "upstream")
        #expect(error["code"]?.stringValue == (body.contains("refusal") ? "upstream_refusal" : "invalid_response"))
        #expect(await fixture.calls.count == 1)
    }
}

@Test func ravenErrorsCannotBeReclassifiedAsFalconRelayErrors() async throws {
    let response = Data(#"{"error":{"origin":"relay","code":"","message":"synthetic"}}"#.utf8)
    let transport: UpstreamHTTPClient.Transport = { request in
        (
            response,
            HTTPURLResponse(
                url: request.url!, statusCode: 502, httpVersion: nil, headerFields: ["X-Falcon-Error-Origin": "relay"])!
        )
    }
    try await withFixture(upstreamTransport: transport) { fixture in
        let issued = try await ravenSource(fixture)
        let cases = [("v1/models", "GET", nil as Data?), ("v1/systemone", "POST", ravenInput as Data?)]
        for (path, method, body) in cases {
            let reply = try await send(fixture, path: path, method: method, body: body, token: issued.token)
            #expect(reply.status == 502 && reply.body == response)
            #expect(reply.response.value(forHTTPHeaderField: "X-Falcon-Error-Origin") == "upstream")
        }
        let summary = try #require(await fixture.store.requests().first)
        #expect(summary.errorCode == "upstream_http_502")
        #expect(try await fixture.store.detail(id: summary.id)?.upstreamResponse == response)
        #expect(await fixture.calls.count == 2)
    }
}

@Test func ravenPreservesNativeExtensionsAndRejectsStreamingLocally() async throws {
    let input = Data(
        #"{"model":"microsoft-decision-1","state":null,"stream":false,"questions":{"q":{"type":"future","extra":7}}}"#
            .utf8)
    let output = Data(#"{"answers":{"q":{"type":"future","result":"synthetic"}}}"#.utf8)
    let transport: UpstreamHTTPClient.Transport = { request in
        #expect(request.httpBody == input)
        return (output, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    try await withFixture(upstreamTransport: transport) { fixture in
        let issued = try await ravenSource(fixture)
        let accepted = try await send(fixture, path: "v1/systemone", body: input, token: issued.token)
        #expect(accepted.status == 200 && accepted.body == output)
        let streaming = Data(
            #"{"model":"microsoft-decision-1","state":"synthetic","stream":true,"questions":{"q":{"type":"noul"}}}"#
                .utf8)
        let rejected = try await send(fixture, path: "v1/systemone", body: streaming, token: issued.token)
        #expect(rejected.status == 422)
        #expect(await fixture.calls.count == 1)
        let records = try await fixture.store.requests()
        #expect(records.contains { $0.status == .invalidResponse && $0.upstreamProvider == .raven })
        #expect(records.contains { $0.status == .rejected && $0.upstreamProvider == .raven })
    }
}
