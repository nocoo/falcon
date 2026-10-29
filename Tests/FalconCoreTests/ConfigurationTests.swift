import Foundation
import GRDB
import Testing

@testable import FalconCore

@Test func existingSourcesRequireExplicitConnectionSelection() async throws {
    let marker = UUID()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FalconUnselectedTests-\(marker)")
    let path = directory.appendingPathComponent("store.sqlite").path
    let store = try DecisionStore(path: path, testRunID: marker)
    let manager = ConfigurationManager(store: store, vault: .memory())
    let profile = try await manager.saveProfile(UpstreamProfile(name: "Existing"), apiKey: "synthetic")
    let source = try await manager.createSource(name: "Existing agent", profileID: profile.id)
    guard try await store.testMarkerMatches(marker) else { throw FalconError("test_marker", "Invalid fixture.") }
    let database = try DatabaseQueue(path: path)
    try await database.write { db in try db.execute(sql: "DELETE FROM active_connection") }
    try database.close()
    #expect(try await manager.authenticate(token: source.token).source.id == source.source.id)
    let failure = FalconError("connection_not_selected", "Select an active connection in Falcon.", status: 503)
    await #expect(throws: failure) { try await manager.acquire(token: source.token) }
    try await manager.selectProfile(profile.id)
    let snapshot = try await manager.acquire(token: source.token)
    #expect(snapshot.profile.id == profile.id)
    await manager.release(snapshot)
    try await store.close()
    try FileManager.default.removeItem(at: directory)
}

@Test func activeConnectionSwitchUpdatesAllSourcesAndKeepsInflightSnapshot() async throws {
    let marker = UUID()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FalconSelectionTests-\(marker)")
    let path = directory.appendingPathComponent("store.sqlite").path
    let store = try DecisionStore(path: path, testRunID: marker)
    let vault = CredentialVault.memory()
    let manager = ConfigurationManager(store: store, vault: vault)
    let first = try await manager.saveProfile(UpstreamProfile(name: "First"), apiKey: "synthetic-first")
    let source1 = try await manager.createSource(name: "One", profileID: first.id)
    let source2 = try await manager.createSource(name: "Two", profileID: first.id)
    let inFlight = try await manager.acquire(token: source1.token)
    let second = try await manager.saveProfile(
        UpstreamProfile(name: "Second", provider: .raven, baseURL: "http://127.0.0.1:7024"), apiKey: "synthetic-second")
    try await manager.selectProfile(second.id)
    #expect(try await store.activeProfileID() == second.id)
    #expect(try await store.sources().allSatisfy { $0.profileID == second.id })
    for token in [source1.token, source2.token] {
        let snapshot = try await manager.acquire(token: token)
        #expect(snapshot.profile.id == second.id && snapshot.credential == "synthetic-second")
        await manager.release(snapshot)
    }
    #expect(inFlight.profile.id == first.id && inFlight.credential == "synthetic-first")
    await #expect(throws: FalconError.self) { try await manager.selectProfile(UUID()) }
    #expect(try await store.activeProfileID() == second.id)
    await manager.release(inFlight)
    try await store.close()
    let reopened = try DecisionStore(path: path, testRunID: marker)
    #expect(try await reopened.activeProfileID() == second.id)
    #expect(try await reopened.sources().allSatisfy { $0.profileID == second.id })
    guard try await reopened.testMarkerMatches(marker) else { throw FalconError("test_marker", "Invalid fixture.") }
    try await reopened.close()
    try FileManager.default.removeItem(at: directory)
}

@Test func configurationRotatesKeysAndKeepsInflightProfileVersion() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "FalconConfigurationTests-\(UUID().uuidString)")
    let marker = UUID()
    let store = try DecisionStore(path: directory.appendingPathComponent("store.sqlite").path, testRunID: marker)
    let vault = CredentialVault.memory()
    let manager = ConfigurationManager(store: store, vault: vault)
    let profile = try await manager.saveProfile(
        UpstreamProfile(name: "Primary", baseURL: "https://api.example.test/base/"), apiKey: "synthetic-one")
    #expect(profile.baseURL == "https://api.example.test/base")
    let issued = try await manager.createSource(name: "IDE", profileID: profile.id, iconID: "codex")
    #expect(issued.source.iconID == "codex")
    #expect(issued.token.hasPrefix("falcon_"))
    #expect(issued.token.count == 50)
    let snapshot = try await manager.acquire(token: issued.token)
    #expect(snapshot.identity.source.iconID == "codex")
    #expect(snapshot.endpoint.absoluteString == "https://api.example.test/base/v1/systemone")
    #expect(snapshot.credential == "synthetic-one")

    var edited = profile
    edited.baseURL = "https://other.example.test/"
    await #expect(throws: (any Error).self) { try await manager.saveProfile(edited, apiKey: nil) }
    let updated = try await manager.saveProfile(edited, apiKey: "synthetic-two")
    #expect(updated.revision == profile.revision + 1)
    #expect(snapshot.profile.baseURL == profile.baseURL)
    #expect(try vault.read(id: profile.credentialID) == "synthetic-one")
    let newSnapshot = try await manager.acquire(token: issued.token)
    #expect(newSnapshot.credential == "synthetic-two")
    #expect(newSnapshot.endpoint.absoluteString == "https://other.example.test/v1/systemone")
    vault.setMemoryRemovalFailure(true)
    await manager.release(snapshot)
    #expect(try vault.read(id: profile.credentialID) == "synthetic-one")
    #expect(try await store.profiles().first?.credentialID == updated.credentialID)
    vault.setMemoryRemovalFailure(false)
    await manager.release(newSnapshot)
    #expect(try vault.read(id: profile.credentialID) == nil)

    let rotated = try await manager.rotateKey(sourceID: issued.source.id)
    await #expect(throws: (any Error).self) { try await manager.authenticate(token: issued.token) }
    #expect(try await manager.authenticate(token: rotated.token).source.id == issued.source.id)
    try await manager.revokeKey(sourceID: issued.source.id)
    await #expect(throws: (any Error).self) { try await manager.authenticate(token: rotated.token) }
    #expect(try await store.testMarkerMatches(marker))
    guard try await store.testMarkerMatches(marker) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try FileManager.default.removeItem(at: directory)
}

@Test(arguments: [UpstreamProvider.typeSafe, .raven])
func configurationProviderChangesRequireNewCredentialsAndPreserveSnapshots(provider: UpstreamProvider) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "FalconProviderConfigurationTests-\(UUID().uuidString)")
    let marker = UUID()
    let store = try DecisionStore(path: directory.appendingPathComponent("store.sqlite").path, testRunID: marker)
    let vault = CredentialVault.memory()
    let manager = ConfigurationManager(store: store, vault: vault)
    let profile = try await manager.saveProfile(
        UpstreamProfile(name: "Synthetic", provider: provider, baseURL: "https://shared.example.test"),
        apiKey: "synthetic-original")
    let issued = try await manager.createSource(name: "Agent", profileID: profile.id)
    let first = try await manager.acquire(token: issued.token)
    let second = try await manager.acquire(token: issued.token)
    var edited = profile
    edited.provider = provider == .typeSafe ? .raven : .typeSafe
    edited.credentialID = UUID().uuidString
    let failure = FalconError("credential_required", "A key is required for a new upstream target.")
    await #expect(throws: failure) { try await manager.saveProfile(edited, apiKey: nil) }
    await #expect(throws: failure) { try await manager.saveProfile(edited, apiKey: "") }
    #expect(try await store.profiles() == [profile])
    #expect(try vault.ownedIDs() == [profile.credentialID])

    let updated = try await manager.saveProfile(edited, apiKey: "synthetic-replacement")
    #expect(updated.id == profile.id && updated.provider == edited.provider)
    #expect(updated.baseURL == profile.baseURL && updated.revision == profile.revision + 1)
    #expect(updated.credentialID != profile.credentialID && updated.credentialID != edited.credentialID)
    #expect(try await store.sources().map(\.id) == [issued.source.id])
    #expect(try await store.sourceKeys().map(\.id) == [issued.key.id])
    #expect(first.profile == profile && second.profile == profile)
    #expect(first.credential == "synthetic-original" && second.credential == "synthetic-original")
    let replacement = try await manager.acquire(token: issued.token)
    #expect(replacement.profile == updated && replacement.credential == "synthetic-replacement")
    #expect(replacement.endpoint == first.endpoint)
    #expect(replacement.identity.source.id == first.identity.source.id)
    #expect(replacement.identity.keyID == first.identity.keyID)
    await manager.release(first)
    #expect(try vault.read(id: profile.credentialID) == "synthetic-original")
    await manager.release(second)
    #expect(try vault.read(id: profile.credentialID) == nil)

    var renamed = updated
    renamed.name = "Renamed"
    let saved = try await manager.saveProfile(renamed, apiKey: nil)
    #expect(saved.provider == updated.provider && saved.credentialID == updated.credentialID)
    #expect(replacement.profile == updated)
    await manager.release(replacement)
    #expect(try vault.read(id: updated.credentialID) == "synthetic-replacement")
    guard try await store.testMarkerMatches(marker) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try await store.close()
    try FileManager.default.removeItem(at: directory)
}

@Test func configurationRejectsInvalidTargetsAndDisabledSources() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "FalconConfigurationTests-\(UUID().uuidString)")
    let marker = UUID()
    let store = try DecisionStore(path: directory.appendingPathComponent("store.sqlite").path, testRunID: marker)
    let manager = ConfigurationManager(store: store, vault: .memory())
    for target in [
        "http://api.example.test", "https://user:pass@api.example.test", "https://api.example.test/v1/systemone",
        "https://127.0.0.1:19823", "http://localhost:7024", "http://127.0.0.2:7024", "http://127.1:7024",
        "http://127.0.0.1", "http://127.0.0.1:0", "http://127.0.0.1:7024/v1/systemone",
    ] {
        await #expect(throws: (any Error).self) {
            try await manager.saveProfile(UpstreamProfile(name: "Bad", baseURL: target), apiKey: "synthetic")
        }
    }
    let profile = try await manager.saveProfile(UpstreamProfile(name: "Valid"), apiKey: "synthetic")
    let issued = try await manager.createSource(name: "Agent", profileID: profile.id)
    var source = issued.source
    source.enabled = false
    try await manager.saveSource(source)
    await #expect(throws: (any Error).self) { try await manager.authenticate(token: issued.token) }
    await #expect(throws: (any Error).self) { try await manager.authenticate(token: "falcon_invalid") }
    var disabledProfile = profile
    disabledProfile.enabled = false
    _ = try await manager.saveProfile(disabledProfile, apiKey: nil)
    try await manager.saveSource(source)
    source.enabled = true
    source.archived = true
    try await manager.saveSource(source)
    #expect(try await store.sources().first?.archived == true)
    source.archived = false
    source.enabled = true
    await #expect(throws: (any Error).self) { try await manager.saveSource(source) }
    let liveProfile = try await manager.saveProfile(UpstreamProfile(name: "Other"), apiKey: "synthetic-other")
    try await manager.selectProfile(liveProfile.id)
    source.profileID = liveProfile.id
    try await manager.saveSource(source)
    source.profileID = disabledProfile.id
    try await manager.saveSource(source)
    source.profileID = UUID()
    try await manager.saveSource(source)
    #expect(try await store.sources().first?.profileID == liveProfile.id)
    guard try await store.testMarkerMatches(marker) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try FileManager.default.removeItem(at: directory)
}

@Test func configurationAllowsLoopbackButRejectsListenerAsUpstream() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "FalconConfigurationTests-\(UUID().uuidString)")
    let marker = UUID()
    let store = try DecisionStore(path: directory.appendingPathComponent("store.sqlite").path, testRunID: marker)
    let manager = ConfigurationManager(store: store, vault: .memory())
    let profile = try await manager.saveProfile(
        UpstreamProfile(name: "Local", baseURL: "http://127.0.0.1:7024/"), apiKey: "synthetic-local")
    #expect(profile.baseURL == "http://127.0.0.1:7024")
    let issued = try await manager.createSource(name: "Agent", profileID: profile.id)
    let snapshot = try await manager.acquire(token: issued.token)
    #expect(snapshot.endpoint.absoluteString == "http://127.0.0.1:7024/v1/systemone")
    await manager.release(snapshot)
    await manager.registerListener(port: 7024)
    await #expect(throws: FalconError.self) { try await manager.acquire(token: issued.token) }
    await #expect(throws: FalconError.self) { try await manager.saveProfile(profile, apiKey: nil) }
    await manager.unregisterListener(port: 7024)
    let restored = try await manager.acquire(token: issued.token)
    await manager.release(restored)
    guard try await store.testMarkerMatches(marker) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try await store.close()
    try FileManager.default.removeItem(at: directory)
}

@Test func configurationReconcilesOnlyUnreferencedOwnCredentials() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "FalconConfigurationTests-\(UUID().uuidString)")
    let marker = UUID()
    let store = try DecisionStore(path: directory.appendingPathComponent("store.sqlite").path, testRunID: marker)
    let vault = CredentialVault.memory()
    let manager = ConfigurationManager(store: store, vault: vault)
    let profile = try await manager.saveProfile(UpstreamProfile(name: "Current"), apiKey: "synthetic-current")
    let orphan = UUID().uuidString
    try vault.write(id: orphan, value: "synthetic-old")
    let restarted = ConfigurationManager(store: store, vault: vault)
    try await restarted.reconcileCredentials()
    #expect(try vault.read(id: orphan) == nil)
    #expect(try vault.read(id: profile.credentialID) == "synthetic-current")
    guard try await store.testMarkerMatches(marker) else {
        throw FalconError("test_marker_mismatch", "Test cleanup refused.")
    }
    try FileManager.default.removeItem(at: directory)
}
