//
//  RaceEngineerTests.swift
//  RaceEngineerTests
//
//  Created by Kevin Mangubat on 8/13/26.
//

import XCTest
import RaceEngineerAIShared
import TelemetryKit
@testable import RaceEngineer

final class RaceEngineerTests: XCTestCase {
    private let expectedQuery = KeychainCredentialQuery(
        service: "RaceEngineer.GEMINI_API_KEY",
        account: "local-development"
    )

    override func setUpWithError() throws {
    }

    override func tearDownWithError() throws {
    }

    #if DEBUG
    func testDevelopmentProxyConfigurationUsesSimulatorDefault() {
        let url = DevelopmentVoiceProxyConfiguration.baseURL(environment: [:], isSimulator: true)
        XCTAssertEqual(url?.absoluteString, "http://127.0.0.1:3004")
        XCTAssertNil(DevelopmentVoiceProxyConfiguration.baseURL(environment: [:], isSimulator: false))
    }

    func testDevelopmentProxyConfigurationAcceptsDeviceOverrideAndRejectsInvalidURLs() {
        let valid = ["RACE_ENGINEER_PROXY_URL": "http://192.168.1.20:3000"]
        XCTAssertEqual(
            DevelopmentVoiceProxyConfiguration.baseURL(environment: valid, isSimulator: false)?.absoluteString,
            "http://192.168.1.20:3000"
        )

        for value in ["", "not-a-url", "ftp://example.com", "http://user:pass@example.com", "http://example.com/path"] {
            XCTAssertNil(DevelopmentVoiceProxyConfiguration.baseURL(
                environment: ["RACE_ENGINEER_PROXY_URL": value],
                isSimulator: true
            ))
        }
    }
    #endif

    func testCredentialReadsUseStableLocalDevelopmentIdentityAndTrimValue() throws {
        let accessor = RecordingKeychainCredentialAccessor()
        accessor.lookupResult = .found(Data("  test-value\n".utf8))
        let provider = KeychainCredentialProvider(keychainAccessor: accessor)

        let credential = try provider.credential(for: .geminiAPIKey)

        XCTAssertEqual(credential, "test-value")
        XCTAssertEqual(accessor.lookups, [expectedQuery])
    }

    func testSaveRejectsEmptyValueBeforeWritingToKeychain() throws {
        let accessor = RecordingKeychainCredentialAccessor()
        let provider = KeychainCredentialProvider(keychainAccessor: accessor)

        XCTAssertThrowsError(try provider.save(" \n\t", for: .geminiAPIKey)) { error in
            XCTAssertEqual(error as? KeychainCredentialProviderError, .emptyCredential(kind: .geminiAPIKey))
        }

        XCTAssertTrue(accessor.updates.isEmpty)
        XCTAssertTrue(accessor.additions.isEmpty)
    }

    func testSaveUpdatesExistingCredential() throws {
        let accessor = RecordingKeychainCredentialAccessor()
        accessor.updateStatus = errSecSuccess
        let provider = KeychainCredentialProvider(keychainAccessor: accessor)

        try provider.save("  replacement-value ", for: .geminiAPIKey)

        XCTAssertEqual(accessor.updatedStrings, ["replacement-value"])
        XCTAssertEqual(accessor.updates.map(\.query), [expectedQuery])
        XCTAssertTrue(accessor.additions.isEmpty)
    }

    func testSaveAddsCredentialWhenItemDoesNotExist() throws {
        let accessor = RecordingKeychainCredentialAccessor()
        accessor.updateStatus = errSecItemNotFound
        accessor.addStatus = errSecSuccess
        let provider = KeychainCredentialProvider(keychainAccessor: accessor)

        try provider.save("new-value", for: .geminiAPIKey)

        XCTAssertEqual(accessor.updatedStrings, ["new-value"])
        XCTAssertEqual(accessor.addedStrings, ["new-value"])
        XCTAssertEqual(accessor.additions.map(\.query), [expectedQuery])
    }

    func testDeleteTreatsMissingCredentialAsSuccess() throws {
        let accessor = RecordingKeychainCredentialAccessor()
        accessor.deleteStatus = errSecItemNotFound
        let provider = KeychainCredentialProvider(keychainAccessor: accessor)

        try provider.deleteCredential(for: .geminiAPIKey)

        XCTAssertEqual(accessor.deletions, [expectedQuery])
    }

    func testMicrophoneInputUnavailableHasActionableDescription() {
        XCTAssertEqual(
            GeminiLiveAudioBridgeError.microphoneInputUnavailable.localizedDescription,
            "No microphone input is available. Check your audio input and microphone permission."
        )
    }

    @MainActor
    func testSelectedSessionContextSetterIsReadyForBackendId() async throws {
        let recorder = LiveVoiceClientRecorder()
        let voiceClient = RecordingRealtimeVoiceClient(recorder: recorder)

        await voiceClient.setRaceSessionContext("server-resolved-id")
        try await Task.sleep(for: .milliseconds(50))

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(snapshot.raceSessionId, "server-resolved-id")
    }

    @MainActor
    func testResolvedRaceSessionIdUpdatesVoiceContextAndViewModel() async throws {
        let recorder = LiveVoiceClientRecorder()
        let voiceClient = RecordingRealtimeVoiceClient(recorder: recorder)
        let viewModel = TuningAdvisorViewModel(liveVoiceClient: voiceClient)

        viewModel.setResolvedRaceSessionId("server-resolved-id")
        try await Task.sleep(for: .milliseconds(50))

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(viewModel.resolvedRaceSessionId, "server-resolved-id")
        XCTAssertEqual(snapshot.raceSessionId, "server-resolved-id")

        viewModel.setResolvedRaceSessionId(nil)
        try await Task.sleep(for: .milliseconds(50))
        let cleared = await recorder.snapshot()
        XCTAssertNil(viewModel.resolvedRaceSessionId)
        XCTAssertNil(cleared.raceSessionId)
    }

    @MainActor
    func testTypedMessageUsesLiveVoiceClient() async throws {
        let recorder = LiveVoiceClientRecorder()
        let voiceClient = RecordingRealtimeVoiceClient(recorder: recorder)
        let viewModel = TuningAdvisorViewModel(liveVoiceClient: voiceClient)
        viewModel.driverQueryText = "  The car pushes on corner entry.  "

        viewModel.sendTypedLiveMessage()
        try await Task.sleep(for: .milliseconds(50))

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(snapshot.connectCount, 1)
        XCTAssertEqual(snapshot.sentTexts, ["The car pushes on corner entry."])
    }

    @MainActor
    func testTypedMessageIgnoresWhitespace() async throws {
        let recorder = LiveVoiceClientRecorder()
        let voiceClient = RecordingRealtimeVoiceClient(recorder: recorder)
        let viewModel = TuningAdvisorViewModel(liveVoiceClient: voiceClient)
        viewModel.driverQueryText = " \n\t "

        viewModel.sendTypedLiveMessage()
        try await Task.sleep(for: .milliseconds(50))

        let snapshot = await recorder.snapshot()
        XCTAssertEqual(snapshot.connectCount, 0)
        XCTAssertTrue(snapshot.sentTexts.isEmpty)
    }
}

private actor LiveVoiceClientRecorder {
    struct Snapshot: Equatable {
        let connectCount: Int
        let sentTexts: [String]
        let raceSessionId: String?
    }

    private(set) var connectCount = 0
    private(set) var sentTexts: [String] = []
    private(set) var raceSessionId: String?

    func recordConnect() {
        connectCount += 1
    }

    func recordRaceSessionContext(_ raceSessionId: String?) {
        self.raceSessionId = raceSessionId
    }

    func recordText(_ text: String) {
        sentTexts.append(text)
    }

    func snapshot() -> Snapshot {
        Snapshot(connectCount: connectCount, sentTexts: sentTexts, raceSessionId: raceSessionId)
    }
}

private struct RecordingRealtimeVoiceClient: RealtimeVoiceClient {
    let capabilities = VoiceCapabilities(
        supportsBargeIn: true,
        supportsToolCalls: true,
        supportsStreamingAudio: true,
        supportsSessionResumption: false
    )

    let recorder: LiveVoiceClientRecorder

    func connect() async throws {
        await recorder.recordConnect()
    }

    func disconnect() async {}
    func sendAudioFrame(_ frame: Data) async throws {}

    func sendText(_ text: String) async throws {
        await recorder.recordText(text)
    }

    func sendToolResponse(_ response: VoiceToolResponse) async throws {}

    func setRaceSessionContext(_ raceSessionId: String?) async {
        await recorder.recordRaceSessionContext(raceSessionId)
    }

    func events() -> AsyncThrowingStream<VoiceEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private final class RecordingKeychainCredentialAccessor: KeychainCredentialAccessing, @unchecked Sendable {
    struct Write: Equatable {
        let data: Data
        let query: KeychainCredentialQuery
    }

    var lookupResult: KeychainCredentialLookupResult = .failure(errSecItemNotFound)
    var updateStatus: OSStatus = errSecItemNotFound
    var addStatus: OSStatus = errSecSuccess
    var deleteStatus: OSStatus = errSecSuccess

    private(set) var lookups: [KeychainCredentialQuery] = []
    private(set) var updates: [Write] = []
    private(set) var additions: [Write] = []
    private(set) var deletions: [KeychainCredentialQuery] = []

    var updatedStrings: [String] {
        updates.compactMap { String(data: $0.data, encoding: .utf8) }
    }

    var addedStrings: [String] {
        additions.compactMap { String(data: $0.data, encoding: .utf8) }
    }

    func credentialData(matching query: KeychainCredentialQuery) -> KeychainCredentialLookupResult {
        lookups.append(query)
        return lookupResult
    }

    func addCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus {
        additions.append(Write(data: data, query: query))
        return addStatus
    }

    func updateCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus {
        updates.append(Write(data: data, query: query))
        return updateStatus
    }

    func deleteCredential(matching query: KeychainCredentialQuery) -> OSStatus {
        deletions.append(query)
        return deleteStatus
    }
}
