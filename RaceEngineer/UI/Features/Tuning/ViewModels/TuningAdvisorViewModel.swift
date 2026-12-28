import CarPerformanceTuningKit
import Foundation
import Observation
import RaceEngineerAIShared
import TelemetryKit

@MainActor
@Observable
public final class TuningAdvisorViewModel {
    public private(set) var selectedSessionSummary: RecordedSessionSummary?
    public private(set) var resolvedRaceSessionId: String?
    public private(set) var extractedEvidence: [CornerEvidence]?
    public var selectedImageURLs: [URL]?
    public var setupSnapshot: SettingsCatalogModel
    public var driverQueryText = ""
    public private(set) var isListening = false
    public private(set) var isSpeaking = false
    public private(set) var speechLevel: Float = 0
    public private(set) var isAnalyzing = false
    public private(set) var tuningResponse: TuningResponse?
    public private(set) var spokenResponseText: String?
    public private(set) var validationError: String?
    public private(set) var lastError: String?
    public private(set) var credentialDebugMessage: String?
    public private(set) var progress = 0.0

    private let aiClient: any TuningAIClient
    private let speechTranscriber: AudioSpeechTranscriber
    private let evidenceLoader: TelemetryEvidenceLoader
    private let requestBuilder: TuningRequestBuilder
    private let evidenceExtractor: any EvidenceExtractor
    private let feedbackProvider: any FeedbackProvider
    private let responseSynthesizer: SpeechResponseSynthesizer
    private let responseFormatter: TuningResponseFormatter
    private let liveVoiceClient: (any RealtimeVoiceClient)?
    private let liveAudioBridge: GeminiLiveAudioBridge?
    private var evidenceTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var transcriptTask: Task<Void, Never>?
    private var speechStateTask: Task<Void, Never>?
    private var liveEventTask: Task<Void, Never>?

    init(
        aiClient: any TuningAIClient = MockAIClient(),
        speechTranscriber: AudioSpeechTranscriber? = nil,
        evidenceLoader: TelemetryEvidenceLoader = TelemetryEvidenceLoader(),
        requestBuilder: TuningRequestBuilder = TuningRequestBuilder(),
        evidenceExtractor: any EvidenceExtractor = PassthroughEvidenceExtractor(),
        feedbackProvider: any FeedbackProvider = StaticFeedbackProvider(text: ""),
        responseSynthesizer: SpeechResponseSynthesizer? = nil,
        responseFormatter: TuningResponseFormatter = TuningResponseFormatter(),
        liveVoiceClient: (any RealtimeVoiceClient)? = nil,
        liveAudioBridge: GeminiLiveAudioBridge? = nil,
        setupSnapshot: SettingsCatalogModel = SettingsCatalogModel(values: [:]),
        credentialDebugMessage: String? = nil
    ) {
        self.aiClient = aiClient
        self.speechTranscriber = speechTranscriber ?? AudioSpeechTranscriber()
        self.evidenceLoader = evidenceLoader
        self.requestBuilder = requestBuilder
        self.evidenceExtractor = evidenceExtractor
        self.feedbackProvider = feedbackProvider
        self.responseSynthesizer = responseSynthesizer ?? SpeechResponseSynthesizer()
        self.responseFormatter = responseFormatter
        self.liveVoiceClient = liveVoiceClient
        self.liveAudioBridge = liveAudioBridge
        self.setupSnapshot = setupSnapshot
        self.credentialDebugMessage = credentialDebugMessage
    }

    public func toggleVoiceInput() async {
        guard let liveVoiceClient, let liveAudioBridge else {
            await toggleFallbackVoiceInput()
            return
        }

        if isListening {
            liveAudioBridge.stopCapture()
            do {
                try await liveVoiceClient.endAudioInput()
            } catch {
                lastError = error.localizedDescription
            }
            isListening = false
            speechLevel = 0
            return
        }

        do {
            try await startLiveSessionIfNeeded(using: liveVoiceClient)
            try await liveAudioBridge.startCapture { [weak self, liveVoiceClient] frame in
                Task { @MainActor [weak self, liveVoiceClient] in
                    do {
                        try await liveVoiceClient.sendAudioFrame(frame)
                    } catch {
                        self?.recordLiveError(error)
                    }
                }
            }
            isListening = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func toggleFallbackVoiceInput() async {
        if speechTranscriber.isRecording {
            speechTranscriber.stopRecording()
            transcriptTask?.cancel()
        } else {
            await speechTranscriber.startRecording()
            startTranscriptSynchronization()
        }
        isListening = speechTranscriber.isRecording
        speechLevel = speechTranscriber.audioLevel
        isSpeaking = responseSynthesizer.isSpeaking
        lastError = speechTranscriber.lastError
    }

    public func stopVoiceResponse() {
        responseSynthesizer.stop()
        liveAudioBridge?.stopOutput()
        isSpeaking = false
    }

    public func updateCredentialDebugMessage(_ message: String?) {
        credentialDebugMessage = message
    }

    public func setResolvedRaceSessionId(_ raceSessionId: String?) {
        resolvedRaceSessionId = raceSessionId
        if let liveVoiceClient {
            Task { [liveVoiceClient] in
                await liveVoiceClient.setRaceSessionContext(raceSessionId)
            }
        }
    }

    public func selectSession(_ session: RecordedSessionSummary) {
        evidenceTask?.cancel()
        selectedSessionSummary = session
        resolvedRaceSessionId = nil
        if let liveVoiceClient {
            Task { [liveVoiceClient] in
                await liveVoiceClient.setRaceSessionContext(nil)
            }
        }
        extractedEvidence = nil
        progress = 0
        lastError = nil

        evidenceTask = Task { [weak self, evidenceLoader] in
            do {
                let result = try await evidenceLoader.load(fileURL: session.fileURL) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.progress = progress }
                }
                guard !Task.isCancelled else { return }
                self?.extractedEvidence = result.cornerEvidence
                self?.progress = 1
            } catch is CancellationError {
                return
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }

    public func submitTuningRequest() {
        guard liveVoiceClient == nil else {
            sendTypedLiveMessage()
            return
        }

        analysisTask?.cancel()
        validationError = nil
        lastError = nil
        tuningResponse = nil
        isAnalyzing = true

        let request = requestBuilder.makeRequest(
            setupSnapshot: setupSnapshot,
            evidence: evidenceExtractor.extractEvidence(from: extractedEvidence ?? []),
            feedback: DriverFeedbackBundle(feedbackText: driverQueryText.isEmpty ? feedbackProvider.feedback().feedbackText : driverQueryText)
        )

        analysisTask = Task { [weak self, aiClient] in
            do {
                let response = try await aiClient.generateResponse(for: request)
                let isValid = EvidenceTraceValidator().validate(response, against: request.evidence)
                guard !Task.isCancelled else { return }
                self?.tuningResponse = response
                guard isValid else {
                    self?.validationError = "The AI response could not be traced to the supplied telemetry evidence."
                    self?.spokenResponseText = nil
                    self?.responseSynthesizer.stop()
                    self?.isSpeaking = false
                    self?.isAnalyzing = false
                    return
                }

                self?.validationError = nil
                let spokenText = self?.responseFormatter.summary(for: response)
                self?.spokenResponseText = spokenText
                if let spokenText {
                    self?.responseSynthesizer.speak(spokenText)
                    self?.isSpeaking = true
                    self?.startSpeechStateSynchronization()
                }
            } catch is CancellationError {
                self?.isAnalyzing = false
                return
            } catch {
                self?.lastError = error.localizedDescription
                self?.isAnalyzing = false
            }
        }
    }

    func sendTypedLiveMessage() {
        guard let liveVoiceClient else {
            submitTuningRequest()
            return
        }

        let message = driverQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }

        analysisTask?.cancel()
        validationError = nil
        lastError = nil
        tuningResponse = nil
        spokenResponseText = nil
        isAnalyzing = true

        analysisTask = Task { [weak self, liveVoiceClient] in
            do {
                try await self?.startLiveSessionIfNeeded(using: liveVoiceClient)
                guard !Task.isCancelled else { return }
                try await liveVoiceClient.sendText(message)
            } catch is CancellationError {
                return
            } catch {
                self?.lastError = error.localizedDescription
            }
            self?.isAnalyzing = false
        }
    }

    public func cancelWork() {
        evidenceTask?.cancel()
        analysisTask?.cancel()
        speechTranscriber.stopRecording()
        responseSynthesizer.stop()
        liveAudioBridge?.stop()
        transcriptTask?.cancel()
        speechStateTask?.cancel()
        liveEventTask?.cancel()
        if let liveVoiceClient {
            Task { await liveVoiceClient.disconnect() }
        }
        isListening = false
        isSpeaking = false
        isAnalyzing = false
    }

    private func startTranscriptSynchronization() {
        transcriptTask?.cancel()
        transcriptTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.driverQueryText = self.speechTranscriber.transcribedText
                self.isListening = self.speechTranscriber.isRecording
                self.speechLevel = self.speechTranscriber.audioLevel
                self.isSpeaking = self.responseSynthesizer.isSpeaking
                if !self.isListening { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func startLiveSessionIfNeeded(using client: any RealtimeVoiceClient) async throws {
        guard liveEventTask == nil else { return }
        try await client.connect()
        liveEventTask = Task { [weak self, client] in
            do {
                for try await event in client.events() {
                    self?.handleLiveEvent(event)
                }
            } catch is CancellationError {
                return
            } catch {
                self?.recordLiveError(error)
            }
        }
    }

    private func handleLiveEvent(_ event: VoiceEvent) {
        switch event {
        case .connected:
            return
        case .disconnected:
            isListening = false
        case .interrupted:
            liveAudioBridge?.stopOutput()
            isSpeaking = false
        case .turnCompleted:
            isSpeaking = false
            isAnalyzing = false
        case .inputTranscript(let text, _):
            driverQueryText = text
        case .outputTranscript(let text, _):
            spokenResponseText = text
            tuningResponse = TuningResponse(answer: text, recommendations: [])
            isAnalyzing = false
        case .outputAudio(let audio):
            liveAudioBridge?.enqueueOutputAudio(audio)
            isSpeaking = true
            isAnalyzing = false
        case .toolRequested:
            return
        }
    }

    private func recordLiveError(_ error: Error) {
        lastError = error.localizedDescription
        isListening = false
    }

    private func startSpeechStateSynchronization() {
        speechStateTask?.cancel()
        speechStateTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.isSpeaking = self.responseSynthesizer.isSpeaking
                if !self.isSpeaking { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

}
