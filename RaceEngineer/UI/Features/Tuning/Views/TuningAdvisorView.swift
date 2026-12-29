import SwiftUI

@MainActor
public struct TuningAdvisorView: View {
    @State private var viewModel: TuningAdvisorViewModel

    init(
        viewModel: TuningAdvisorViewModel? = nil,
        compositionRoot: AppCompositionRoot? = nil
    ) {
        let root = compositionRoot ?? AppCompositionRoot()
        #if DEBUG
        let testRaceSessionId: String? = "9cda93a9-b959-4a15-bc69-908734b1ec02"
        #else
        let testRaceSessionId: String? = nil
        #endif
        let liveVoiceClient = root.makeConfiguredProxyVoiceClient(raceSessionId: testRaceSessionId)

        let fallbackModel = TuningAdvisorViewModel(
            liveVoiceClient: liveVoiceClient,
            liveAudioBridge: VoiceAudioBridge(
                inputSampleRate: GeminiLiveAudioFormat.inputSampleRate,
                outputSampleRate: GeminiLiveAudioFormat.outputSampleRate
            ),
            credentialDebugMessage: liveVoiceClient == nil
                ? "Voice proxy is not configured for this build."
                : nil
        )
        _viewModel = State(initialValue: viewModel ?? fallbackModel)
    }

    public var body: some View {
        ZStack {
            TelemetryColors.background
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    querySection
                    responseSection
                }
                .padding(20)
            }
        }
        .navigationTitle("Tuning Advisor")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            viewModel.cancelWork()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("RACE ENGINEER", systemImage: "steeringwheel")
                .font(TelemetryTypography.label)
                .foregroundStyle(TelemetryColors.steering)

            Text("Ask about your setup")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(TelemetryColors.brightText)

            Text("Describe what the car is doing. Telemetry and setup context can be added when available.")
                .font(.subheadline)
                .foregroundStyle(TelemetryColors.mutedText)
        }
    }

    private var querySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DRIVER QUESTION")
                .font(TelemetryTypography.label)
                .foregroundStyle(TelemetryColors.mutedText)

            TextEditor(text: $viewModel.driverQueryText)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 130)
                .padding(12)
                .background(TelemetryColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(TelemetryColors.cardBorder, lineWidth: 1)
                }
                .foregroundStyle(TelemetryColors.brightText)

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.toggleVoiceInput() }
                } label: {
                    Label(
                        viewModel.isListening ? "Stop listening" : "Speak question",
                        systemImage: viewModel.isListening ? "stop.fill" : "mic.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(viewModel.isListening ? .red : TelemetryColors.steering)

                Button {
                    viewModel.sendTypedLiveMessage()
                } label: {
                    Label("Send message", systemImage: "arrow.up.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(TelemetryColors.steering)
                .disabled(viewModel.driverQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isAnalyzing)
            }

            if viewModel.isListening {
                HStack(spacing: 8) {
                    Circle()
                        .fill(.red)
                        .frame(width: 8, height: 8)
                    Text("LISTENING")
                    Spacer()
                    Text("\(Int(viewModel.speechLevel * 100))%")
                }
                .font(TelemetryTypography.label)
                .foregroundStyle(.red)
            }

            if let error = viewModel.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if let message = viewModel.credentialDebugMessage {
                Label(message, systemImage: "key.slash")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var responseSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ENGINEER RESPONSE")
                .font(TelemetryTypography.label)
                .foregroundStyle(TelemetryColors.mutedText)

            if viewModel.isAnalyzing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Analyzing your question...")
                        .foregroundStyle(TelemetryColors.mutedText)
                }
            } else if let response = viewModel.tuningResponse {
                VStack(alignment: .leading, spacing: 12) {
                    let answer = response.answer.isEmpty
                        ? viewModel.spokenResponseText
                        : response.answer
                    if let answer {
                        Text(answer)
                            .foregroundStyle(TelemetryColors.brightText)
                    }

                    if !response.recommendations.isEmpty {
                        ForEach(Array(response.recommendations.enumerated()), id: \.offset) { _, recommendation in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(recommendation.category.rawValue.uppercased())
                                    .font(TelemetryTypography.label)
                                    .foregroundStyle(TelemetryColors.steering)
                                Text(recommendation.rationale)
                                    .foregroundStyle(TelemetryColors.brightText)
                            }
                        }
                    }

                    if viewModel.spokenResponseText != nil {
                        HStack {
                            Image(systemName: viewModel.isSpeaking ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            Text(viewModel.isSpeaking ? "Speaking response" : "Response ready")
                            Spacer()
                            if viewModel.isSpeaking {
                                Button("Stop") { viewModel.stopVoiceResponse() }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(TelemetryColors.mutedText)
                    }
                }
            } else {
                Text("Your recommendation will appear here.")
                    .foregroundStyle(TelemetryColors.mutedText)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TelemetryColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
