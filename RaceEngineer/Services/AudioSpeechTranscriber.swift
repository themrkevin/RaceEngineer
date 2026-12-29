import AVFoundation
import Foundation
import Observation
import Speech

public enum SpeechPermissionStatus: Sendable, Equatable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unavailable
}

public enum MicrophonePermissionStatus: Sendable, Equatable {
    case notDetermined
    case authorized
    case denied
    case unavailable
}

@MainActor
@Observable
public final class AudioSpeechTranscriber {
    public private(set) var isRecording = false
    public private(set) var transcribedText = ""
    public private(set) var audioLevel: Float = 0
    public private(set) var permissionStatus: SpeechPermissionStatus = .notDetermined
    public private(set) var microphonePermissionStatus: MicrophonePermissionStatus = .notDetermined
    public private(set) var lastError: String?

    private let recognizer: SFSpeechRecognizer?
    private let requiresOnDeviceRecognition: Bool
    private let audioSession = AVAudioSession.sharedInstance()
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isTapInstalled = false
    private var recognitionSessionID: UInt = 0

    public init(locale: Locale = .current, requiresOnDeviceRecognition: Bool = false) {
        recognizer = SFSpeechRecognizer(locale: locale)
        self.requiresOnDeviceRecognition = requiresOnDeviceRecognition
        permissionStatus = Self.currentPermissionStatus(recognizer: recognizer)
        microphonePermissionStatus = Self.currentMicrophonePermissionStatus()
    }

    public func toggleRecording() async {
        if isRecording {
            stopRecording()
        } else {
            await startRecording()
        }
    }

    public func startRecording() async {
        guard !isRecording else { return }
        lastError = nil

        guard await requestPermissions() else { return }
        guard let recognizer, recognizer.isAvailable else {
            permissionStatus = .unavailable
            lastError = "Speech recognition is unavailable."
            return
        }

        if requiresOnDeviceRecognition && !recognizer.supportsOnDeviceRecognition {
            permissionStatus = .unavailable
            lastError = "On-device speech recognition is unavailable for this locale."
            return
        }

        do {
            try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setActive(true)
        } catch {
            lastError = error.localizedDescription
            return
        }

        transcribedText = ""
        recognitionSessionID &+= 1
        let sessionID = recognitionSessionID
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = requiresOnDeviceRecognition
        recognitionRequest = request
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.recognitionSessionID == sessionID else { return }
                if let result { self.transcribedText = result.bestTranscription.formattedString }
                if let error, self.isRecording {
                    self.lastError = error.localizedDescription
                    self.stopRecording()
                }
            }
        }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            lastError = "No microphone input is available."
            stopRecording()
            return
        }

        guard !isTapInstalled else {
            lastError = "Audio input is already active."
            stopRecording()
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.rmsLevel(for: buffer)
            Task { @MainActor [weak self] in
                guard let self, self.recognitionSessionID == sessionID else { return }
                self.audioLevel = level
            }
        }
        isTapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isRecording = true
        } catch {
            lastError = error.localizedDescription
            stopRecording()
        }
    }

    public func stopRecording() {
        guard isRecording || recognitionTask != nil else { return }
        recognitionSessionID &+= 1
        audioEngine.stop()
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isRecording = false
        audioLevel = 0
        try? audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func requestPermissions() async -> Bool {
        let speechStatus = await requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            permissionStatus = speechStatus
            lastError = "Speech recognition permission is required."
            return false
        }

        let microphoneStatus = await requestMicrophonePermission()
        guard microphoneStatus == .authorized else {
            microphonePermissionStatus = microphoneStatus
            lastError = "Microphone permission is required."
            return false
        }

        microphonePermissionStatus = .authorized
        permissionStatus = .authorized
        return true
    }

    private func requestSpeechAuthorization() async -> SpeechPermissionStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: Self.map(status))
            }
        }
    }

    private func requestMicrophonePermission() async -> MicrophonePermissionStatus {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return .authorized
        case .denied:
            return .denied
        case .undetermined:
            let granted = await AVAudioApplication.requestRecordPermission()
            return granted ? .authorized : .denied
        @unknown default:
            return .unavailable
        }
    }

    private static func currentPermissionStatus(recognizer: SFSpeechRecognizer?) -> SpeechPermissionStatus {
        guard recognizer != nil else { return .unavailable }
        return map(SFSpeechRecognizer.authorizationStatus())
    }

    private static func currentMicrophonePermissionStatus() -> MicrophonePermissionStatus {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .authorized
        case .denied: return .denied
        case .undetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }

    private static func rmsLevel(for buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData,
              buffer.frameLength > 0 else { return 0 }

        let samples = channelData[0]
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) {
            let sample = samples[index]
            sum += sample * sample
        }

        return min(1, sqrt(sum / Float(buffer.frameLength)) * 4)
    }

    private static func map(_ status: SFSpeechRecognizerAuthorizationStatus) -> SpeechPermissionStatus {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }
}