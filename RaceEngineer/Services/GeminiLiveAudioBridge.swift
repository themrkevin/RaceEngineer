import AVFoundation
import Foundation
import Observation
import OSLog

enum GeminiLiveAudioBridgeError: Error, LocalizedError {
    case microphonePermissionDenied
    case microphoneInputUnavailable
    case unsupportedAudioFormat

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone permission is required for Gemini Live."
        case .microphoneInputUnavailable:
            return "No microphone input is available. Check your audio input and microphone permission."
        case .unsupportedAudioFormat:
            return "The active audio format is unsupported."
        }
    }
}

@MainActor
@Observable
final class GeminiLiveAudioBridge {
    private let logger = Logger(subsystem: "com.raceengineer", category: "VoiceAudio")
    private let audioSession = AVAudioSession.sharedInstance()
    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let geminiInputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
    private let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)
    private var isTapInstalled = false
    private var isPlayerAttached = false
    private var isPlayerConnected = false

    func startCapture(onFrame: @escaping @Sendable (Data) -> Void) async throws {
        guard !isTapInstalled else { return }
        guard await requestMicrophonePermission() else {
            throw GeminiLiveAudioBridgeError.microphonePermissionDenied
        }
        guard let geminiInputFormat else {
            throw GeminiLiveAudioBridgeError.unsupportedAudioFormat
        }

        try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try audioSession.setActive(true)

        let inputNode = audioEngine.inputNode
        let hardwareFormat = inputNode.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0,
              hardwareFormat.channelCount > 0 else {
            logger.error("Microphone input unavailable; sample rate: \(hardwareFormat.sampleRate, privacy: .public), channels: \(hardwareFormat.channelCount, privacy: .public), input available: \(self.audioSession.isInputAvailable, privacy: .public)")
            throw GeminiLiveAudioBridgeError.microphoneInputUnavailable
        }
        guard let converter = AVAudioConverter(from: hardwareFormat, to: geminiInputFormat) else {
            logger.error("Microphone format conversion unavailable; sample rate: \(hardwareFormat.sampleRate, privacy: .public), channels: \(hardwareFormat.channelCount, privacy: .public), sample format: \(hardwareFormat.commonFormat.rawValue, privacy: .public)")
            throw GeminiLiveAudioBridgeError.unsupportedAudioFormat
        }

        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: nil) { buffer, _ in
            let frameCapacity = AVAudioFrameCount(
                Double(buffer.frameLength) * geminiInputFormat.sampleRate / hardwareFormat.sampleRate
            ) + 1
            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: geminiInputFormat,
                frameCapacity: frameCapacity
            ) else {
                return
            }

            var conversionError: NSError?
            let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, inputStatus in
                inputStatus.pointee = .haveData
                return buffer
            }
            guard status == .haveData,
                  let samples = convertedBuffer.floatChannelData?[0] else {
                return
            }

            let sampleCount = Int(convertedBuffer.frameLength)
            guard sampleCount > 0 else { return }

            var pcm16 = Data(count: sampleCount * MemoryLayout<Int16>.size)
            pcm16.withUnsafeMutableBytes { destination in
                guard let destinationSamples = destination.bindMemory(to: Int16.self).baseAddress else { return }
                for index in 0..<sampleCount {
                    let sample = max(-1, min(1, samples[index]))
                    destinationSamples[index] = Int16(sample * Float(Int16.max))
                }
            }
            onFrame(pcm16)
        }
        isTapInstalled = true

        do {
            try prepareOutputIfNeeded(activateSession: false)
        } catch {
            stopCapture()
            throw error
        }
    }

    func stopCapture() {
        guard isTapInstalled else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        isTapInstalled = false
    }

    func enqueueOutputAudio(_ audio: Data) {
        guard !audio.isEmpty, audio.count.isMultiple(of: MemoryLayout<Int16>.size),
              let playbackFormat else {
            return
        }

        do {
            try prepareOutputIfNeeded(activateSession: true)
        } catch {
            return
        }

        let frameCount = AVAudioFrameCount(audio.count / MemoryLayout<Int16>.size)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: frameCount),
              let targetSamples = buffer.floatChannelData?[0] else {
            return
        }

        audio.withUnsafeBytes { source in
            guard let sourceSamples = source.bindMemory(to: Int16.self).baseAddress else { return }
            for index in 0..<Int(frameCount) {
                targetSamples[index] = Float(sourceSamples[index]) / Float(Int16.max)
            }
        }
        buffer.frameLength = frameCount
        playerNode.scheduleBuffer(buffer)
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func stopOutput() {
        playerNode.stop()
    }

    func stop() {
        stopCapture()
        playerNode.stop()
        audioEngine.stop()
        try? audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func prepareOutputIfNeeded(activateSession: Bool) throws {
        guard let playbackFormat else {
            throw GeminiLiveAudioBridgeError.unsupportedAudioFormat
        }

        if activateSession {
            try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setActive(true)
        }

        if !isPlayerAttached {
            audioEngine.attach(playerNode)
            isPlayerAttached = true
        }

        if !isPlayerConnected {
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: playbackFormat)
            isPlayerConnected = true
        }

        if !audioEngine.isRunning {
            audioEngine.prepare()
            try audioEngine.start()
        }

        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }
}