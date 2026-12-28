import SwiftUI

@MainActor
public struct ConnectionView: View {
    @State private var viewModel: TelemetryViewModel
    @State private var credentialDebugState: AppCredentialDebugState
    private let compositionRoot: AppCompositionRoot
    @State private var ipAddress: String = UserDefaults.standard.string(forKey: "PS5_IP") ?? "192.168.1."

    init(viewModel: TelemetryViewModel? = nil, compositionRoot: AppCompositionRoot? = nil) {
        let root = compositionRoot ?? AppCompositionRoot()
        self.compositionRoot = root
        _viewModel = State(initialValue: viewModel ?? TelemetryViewModel())
        _credentialDebugState = State(initialValue: AppCredentialDebugState(compositionRoot: root))
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                TelemetryColors.background
                    .ignoresSafeArea()

                if viewModel.isConnected {
                    DashboardView(viewModel: viewModel)
                        .transition(.opacity)
                } else {
                    connectionForm
                }
            }
        }
    }

    // MARK: - Connection Form

    private var connectionForm: some View {
        VStack(spacing: 28) {
            Spacer()

            // App Brand Header
            VStack(spacing: 12) {
                Image(systemName: "steeringwheel")
                    .font(.system(size: 72))
                    .foregroundColor(TelemetryColors.brightText)

                Text("RaceEngineer")
                    .font(.largeTitle.bold())
                    .foregroundColor(TelemetryColors.brightText)

                Text("Real-Time GT7 Telemetry & Engineering HUD")
                    .font(TelemetryTypography.unit)
                    .foregroundColor(TelemetryColors.mutedText)
            }

            // IP Configuration Card
            VStack(alignment: .leading, spacing: 10) {
                Text("PLAYSTATION 5 IP ADDRESS")
                    .font(TelemetryTypography.label)
                    .foregroundColor(TelemetryColors.mutedText)

                TextField("192.168.1.XX", text: $ipAddress)
                    .textFieldStyle(.plain)
                    .font(TelemetryTypography.secondaryValue)
                    .padding()
                    .background(TelemetryColors.surfaceSecondary)
                    .cornerRadius(10)
                    .foregroundColor(TelemetryColors.brightText)
                    .keyboardType(.decimalPad)
                    .telemetryMonospacedDigits()
                    .onChange(of: ipAddress) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: "PS5_IP")
                    }

                Text("UDP Ports: Inbound 33740 | Heartbeat 33739")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(TelemetryColors.mutedText.opacity(0.8))
            }
            .padding(.horizontal, 36)

            // Primary Connect Button
            VStack(spacing: 14) {
                Button(action: { viewModel.connect(ipAddress: ipAddress) }) {
                    HStack(spacing: 8) {
                        if viewModel.isConnecting {
                            ProgressView()
                                .tint(Color.black)
                        }
                        Text(viewModel.isConnecting ? "Connecting to GT7..." : "Connect to PS5")
                            .font(.headline)
                            .foregroundColor(.black)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white)
                    .cornerRadius(10)
                }
                .disabled(viewModel.isConnecting)

                // Simulation Mode
                Button(action: { viewModel.connect(ipAddress: "0.0.0.0", isMock: true) }) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.circle.fill")
                        Text("Launch Simulation (Mock 60Hz Stream)")
                    }
                    .font(.subheadline)
                    .foregroundColor(TelemetryColors.mutedText)
                }
                .disabled(viewModel.isConnecting)

                NavigationLink {
                    SessionLogListView()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                        Text("Recorded Sessions")
                    }
                    .font(.subheadline)
                    .foregroundColor(TelemetryColors.mutedText)
                }

                NavigationLink {
                    TuningAdvisorView(compositionRoot: compositionRoot)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.and.mic")
                        Text("Tuning Advisor")
                    }
                    .font(.subheadline)
                    .foregroundColor(TelemetryColors.steering)
                }

                #if DEBUG
                NavigationLink {
                    DeveloperCredentialsView(credentialState: credentialDebugState)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                        Text("Developer Credentials")
                    }
                    .font(.subheadline)
                    .foregroundColor(TelemetryColors.mutedText)
                }
                #endif
            }
            .padding(.horizontal, 36)

            // Error Message Banner
            if let error = viewModel.connectionError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text(error)
                        .font(TelemetryTypography.unit)
                        .foregroundColor(.red)
                }
                .padding(.horizontal, 36)
            }

            Spacer()
        }
    }
}

#Preview("Connection Screen") {
    ConnectionView()
        .preferredColorScheme(.dark)
}

#if DEBUG
@MainActor
private struct DeveloperCredentialsView: View {
    let credentialState: AppCredentialDebugState
    @State private var geminiAPIKey = ""
    @State private var provisioningState: ProvisioningState?

    var body: some View {
        ZStack {
            TelemetryColors.background
                .ignoresSafeArea()

            Form {
                Section("Gemini") {
                    SecureField("Gemini API key", text: $geminiAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("Save / Replace") {
                            saveGeminiAPIKey()
                        }
                        .disabled(geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)

                        Spacer()

                        Button("Remove", role: .destructive) {
                            removeGeminiAPIKey()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Section("Status") {
                    Label(statusText, systemImage: statusSystemImage)
                        .foregroundStyle(statusColor)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Developer Credentials")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            credentialState.refresh()
        }
        .onDisappear {
            geminiAPIKey = ""
        }
    }

    private var statusText: String {
        switch provisioningState {
        case .saved:
            return "Saved"
        case .removed:
            return "Removed"
        case .unavailable:
            return "Unavailable"
        case nil:
            switch credentialState.status {
            case .available:
                return "Configured"
            case .missing, .empty, .unavailable:
                return "Unavailable"
            }
        }
    }

    private var statusSystemImage: String {
        switch statusText {
        case "Configured", "Saved":
            return "key.fill"
        case "Removed":
            return "trash.fill"
        default:
            return "key.slash.fill"
        }
    }

    private var statusColor: Color {
        switch statusText {
        case "Configured", "Saved":
            return .green
        case "Removed":
            return TelemetryColors.mutedText
        default:
            return .orange
        }
    }

    private func saveGeminiAPIKey() {
        do {
            try credentialState.saveGeminiAPIKey(geminiAPIKey)
            geminiAPIKey = ""
            provisioningState = .saved
        } catch {
            provisioningState = .unavailable
        }
    }

    private func removeGeminiAPIKey() {
        do {
            try credentialState.removeGeminiAPIKey()
            geminiAPIKey = ""
            provisioningState = .removed
        } catch {
            provisioningState = .unavailable
        }
    }
}

private enum ProvisioningState {
    case saved
    case removed
    case unavailable
}

#Preview("Developer Credentials") {
    NavigationStack {
        DeveloperCredentialsView(credentialState: AppCredentialDebugState(compositionRoot: AppCompositionRoot()))
    }
    .preferredColorScheme(.dark)
}
#endif

