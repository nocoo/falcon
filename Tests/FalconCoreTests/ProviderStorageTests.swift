import Foundation
import GRDB
import Testing

@testable import FalconCore

@Test func upstreamProfileCodableRejectsMissingOrUnknownProviders() throws {
    #expect(UpstreamProfile(name: "Default").provider == .typeSafe)
    for provider in UpstreamProvider.allCases {
        let profile = UpstreamProfile(name: "Synthetic", provider: provider, credentialID: "memory-only")
        let encoded = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(UpstreamProfile.self, from: encoded) == profile)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["provider"] as? String == provider.rawValue)
        object.removeValue(forKey: "provider")
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(UpstreamProfile.self, from: JSONSerialization.data(withJSONObject: object))
        }
        object["provider"] = "unknown"
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(UpstreamProfile.self, from: JSONSerialization.data(withJSONObject: object))
        }
        object["provider"] = NSNull()
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(UpstreamProfile.self, from: JSONSerialization.data(withJSONObject: object))
        }
    }
}

@Test func requestSummaryCodablePreservesOptionalProvider() throws {
    var summary = sampleDetail().summary
    #expect(summary.upstreamProvider == nil)
    summary.metadata = ["synthetic": "unchanged"]
    let encoded = try JSONEncoder().encode(summary)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(object["upstreamProvider"] == nil)
    #expect(try JSONDecoder().decode(RequestSummary.self, from: encoded) == summary)
    object["upstreamProvider"] = NSNull()
    #expect(
        try JSONDecoder().decode(RequestSummary.self, from: JSONSerialization.data(withJSONObject: object)) == summary)
    for provider in UpstreamProvider.allCases {
        summary.upstreamProvider = provider
        let data = try JSONEncoder().encode(summary)
        #expect(try JSONDecoder().decode(RequestSummary.self, from: data) == summary)
        let stored = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(stored["upstreamProvider"] as? String == provider.rawValue)
        #expect(stored["metadata"] as? [String: String] == ["synthetic": "unchanged"])
    }
    object["upstreamProvider"] = "unknown"
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(RequestSummary.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

@Test(arguments: [UpstreamProvider.typeSafe, .raven]) func storageProvidersPersistAndSnapshotAcrossReopen(
    provider: UpstreamProvider
) async throws {
    let fixture = try StorageFixture()
    let profile = UpstreamProfile(name: "Synthetic", provider: provider, credentialID: "memory-only")
    let source = AgentSource(name: "Agent", profileID: profile.id)
    let key = SourceKey(sourceID: source.id, digest: Data(repeating: 3, count: 32), suffix: "test")
    try await fixture.store.saveProfile(profile)
    try await fixture.store.createSourceWithKey(source, key: key)
    #expect(try await fixture.store.profiles() == [profile])
    let snapshot = try #require(await fixture.store.configurationSnapshot(tokenDigest: key.digest))
    #expect(snapshot.0.source.id == source.id && snapshot.0.keyID == key.id && snapshot.1 == profile)
    let database = try await fixture.connection()
    let kind = try await database.read { connection in
        try String.fetchOne(
            connection, sql: "SELECT kind FROM upstream_profile_providers WHERE profile_id=?",
            arguments: [profile.id.uuidString])
    }
    #expect(kind == provider.rawValue)
    try database.close()
    try await fixture.store.close()
    let reopened = try DecisionStore(
        path: fixture.directory.appendingPathComponent("store.sqlite").path, testRunID: fixture.runID)
    #expect(try await reopened.profiles() == [profile])
    let restored = try #require(await reopened.configurationSnapshot(tokenDigest: key.digest))
    #expect(restored.0.source.id == source.id && restored.0.keyID == key.id && restored.1 == profile)
    #expect(try await reopened.sourceKeys().map(\.id) == [key.id])
    guard try await reopened.testMarkerMatches(fixture.runID) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try await reopened.close()
    try FileManager.default.removeItem(at: fixture.directory)
}

@Test func storageLegacyProfilesKeepIdentityWithoutRewritingTheirTable() async throws {
    let fixture = try StorageFixture()
    let profile = UpstreamProfile(name: "Legacy", revision: 7, credentialID: "memory-only")
    let source = AgentSource(name: "Existing", profileID: profile.id)
    let key = SourceKey(sourceID: source.id, digest: Data(repeating: 4, count: 32), suffix: "old!")
    let history = sampleDetail(status: .succeeded)
    try await fixture.store.saveProfile(profile)
    try await fixture.store.createSourceWithKey(source, key: key)
    try await persist(history, in: fixture.store)
    let database = try await fixture.connection()
    let schema = try await database.write { connection in
        let schema = try String.fetchOne(
            connection, sql: "SELECT sql FROM sqlite_master WHERE name='upstream_profiles'")
        try connection.execute(sql: "DROP TABLE upstream_profile_providers")
        return schema
    }
    try database.close()
    try await fixture.store.close()
    let reopened = try DecisionStore(
        path: fixture.directory.appendingPathComponent("store.sqlite").path, testRunID: fixture.runID)
    #expect(try await reopened.profiles() == [profile])
    let snapshot = try #require(await reopened.configurationSnapshot(tokenDigest: key.digest))
    #expect(snapshot.0.source.id == source.id && snapshot.0.keyID == key.id && snapshot.1 == profile)
    #expect(try await reopened.detail(id: history.id) == history)
    guard try await reopened.testMarkerMatches(fixture.runID) else {
        throw FalconError("test_marker_mismatch", "Test database access refused.")
    }
    let verification = try DatabaseQueue(path: fixture.directory.appendingPathComponent("store.sqlite").path)
    let restoredSchema = try await verification.read { connection in
        let count = try Int.fetchOne(connection, sql: "SELECT COUNT(*) FROM upstream_profile_providers")
        let value = try String.fetchOne(connection, sql: "SELECT sql FROM sqlite_master WHERE name='upstream_profiles'")
        return (count, value)
    }
    #expect(restoredSchema.0 == 0 && restoredSchema.1 == schema)
    try verification.close()
    try await reopened.saveProfile(profile)
    #expect(try await reopened.profiles() == [profile])
    guard try await reopened.testMarkerMatches(fixture.runID) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try await reopened.close()
    try FileManager.default.removeItem(at: fixture.directory)
}

@Test(arguments: [false, true]) func storageInvalidProviderFailsClosed(malformed: Bool) async throws {
    let fixture = try StorageFixture()
    let profile = UpstreamProfile(name: "Synthetic", credentialID: "memory-only")
    let source = AgentSource(name: "Agent", profileID: profile.id)
    let key = SourceKey(sourceID: source.id, digest: Data(repeating: 5, count: 32), suffix: "test")
    try await fixture.store.saveProfile(profile)
    try await fixture.store.createSourceWithKey(source, key: key)
    let database = try await fixture.connection()
    let kind = malformed ? Data("typesafe".utf8).databaseValue : "unknown".databaseValue
    try await database.write { connection in
        try connection.execute(
            sql: "UPDATE upstream_profile_providers SET kind=? WHERE profile_id=?",
            arguments: [kind, profile.id.uuidString])
    }
    try database.close()
    let failure = FalconError("invalid_upstream_provider", "Stored upstream provider is invalid.")
    await #expect(throws: failure) { try await fixture.store.profiles() }
    await #expect(throws: failure) { try await fixture.store.configurationSnapshot(tokenDigest: key.digest) }
    try await fixture.store.close()
    let reopened = try DecisionStore(
        path: fixture.directory.appendingPathComponent("store.sqlite").path, testRunID: fixture.runID)
    await #expect(throws: failure) { try await reopened.profiles() }
    await #expect(throws: failure) { try await reopened.configurationSnapshot(tokenDigest: key.digest) }
    guard try await reopened.testMarkerMatches(fixture.runID) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try await reopened.close()
    try FileManager.default.removeItem(at: fixture.directory)
}

@Test func storageProfileAndProviderSaveRollBackTogether() async throws {
    let fixture = try StorageFixture()
    let profile = UpstreamProfile(name: "Original", credentialID: "synthetic-original")
    let source = AgentSource(name: "Agent", profileID: profile.id)
    let key = SourceKey(sourceID: source.id, digest: Data(repeating: 6, count: 32), suffix: "test")
    try await fixture.store.saveProfile(profile)
    try await fixture.store.createSourceWithKey(source, key: key)
    let database = try await fixture.connection()
    try await database.write { connection in
        try connection.execute(
            sql: """
                CREATE TRIGGER reject_provider_save BEFORE INSERT ON upstream_profile_providers
                WHEN NEW.kind='raven' BEGIN SELECT RAISE(ABORT, 'synthetic provider failure'); END
                """)
    }
    var edited = profile
    edited.name = "Changed"
    edited.provider = .raven
    edited.credentialID = "synthetic-replacement"
    edited.revision += 1
    await #expect(throws: (any Error).self) { try await fixture.store.saveProfile(edited) }
    await #expect(throws: (any Error).self) {
        try await fixture.store.saveProfile(UpstreamProfile(name: "New", provider: .raven))
    }
    #expect(try await fixture.store.profiles() == [profile])
    let snapshot = try #require(await fixture.store.configurationSnapshot(tokenDigest: key.digest))
    #expect(snapshot.1 == profile)
    guard try await fixture.store.testMarkerMatches(fixture.runID) else {
        throw FalconError("test_marker_mismatch", "Test database access refused.")
    }
    try await database.write { connection in try connection.execute(sql: "DROP TRIGGER reject_provider_save") }
    try database.close()
    try await fixture.store.saveProfile(edited)
    #expect(try await fixture.store.profiles() == [edited])
    let updated = try #require(await fixture.store.configurationSnapshot(tokenDigest: key.digest))
    #expect(updated.0.source.id == source.id && updated.0.keyID == key.id && updated.1 == edited)
    try await fixture.finish()
}

@Test(arguments: [RequestStatus.invalidResponse, .upstreamError, .rejected])
func storageFailedResponsesDoNotProjectAnswers(status: RequestStatus) async throws {
    let fixture = try StorageFixture()
    let questions: [String: JSONValue] = [
        "choice": .object(["type": .string("choice"), "criteria": .object(["a": .string("Alpha")])]),
        "score": .object(["type": .string("score")]), "noul": .object(["type": .string("noul")]),
    ]
    var detail = try projectedDetail(at: Date(), status: status, questions: questions, answers: [:])
    detail.summary.httpStatus = 200
    detail.summary.upstreamProvider = .raven
    let answers: [String: JSONValue] = [
        "choice": .object([
            "choice": .string("a"), "confidence": .number(0.9),
            "probabilities": .object(["a": .number(1), "b": .number(0)]),
        ]), "score": .object(["score": .number(1.5), "confidence": .number(0.9)]),
        "noul": .object(["noul": .number(0.9)]),
    ]
    detail.upstreamResponse = try JSONValue.object(["answers": .object(answers)]).data()
    try await persist(detail, in: fixture.store)
    #expect(try await fixture.store.detail(id: detail.id) == detail)
    let database = try await fixture.connection()
    let fingerprint: String? = try await database.read { connection in
        #expect(try Int.fetchOne(connection, sql: "SELECT COUNT(*) FROM questions WHERE length(fingerprint)=32") == 3)
        #expect(
            try Int.fetchOne(
                connection,
                sql: """
                    SELECT COUNT(*) FROM questions WHERE result IS NOT NULL OR confidence IS NOT NULL
                    OR top_probability IS NOT NULL OR margin IS NOT NULL OR numeric_value IS NOT NULL
                    """) == 0)
        return try String.fetchOne(connection, sql: "SELECT hex(fingerprint) FROM questions WHERE type='choice'")
    }
    try database.close()
    #expect(fingerprint != nil)
    let filter = DecisionFilter(questionFingerprint: fingerprint)
    #expect(try await fixture.store.requests(filter: filter).map(\.id) == [detail.id])
    for band in [0, 9] {
        #expect(try await fixture.store.requests(filter: DecisionFilter(confidenceBand: band)).isEmpty)
        #expect(try await fixture.store.requests(filter: DecisionFilter(noulBand: band)).isEmpty)
    }
    let usage = try await fixture.store.usage()
    #expect(usage.questionTypes.reduce(0) { $0 + $1.count } == 3)
    #expect(usage.confidence.allSatisfy { $0.count == 0 } && usage.noul.allSatisfy { $0.count == 0 })
    #expect(usage.decisionGroups.isEmpty)
    try await fixture.finish()
}
