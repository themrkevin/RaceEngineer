import CarPerformanceTuningKit
import Foundation
import Observation
@preconcurrency import OSLog
import RaceEngineerAIProvidersGemini
import RaceEngineerAIShared

enum AppCredentialDebugStatus: Sendable, Equatable {
    case available
    case missing(kind: CredentialKind)
    case empty(kind: CredentialKind)
    case unavailable

    var userMessage: String? {
        switch self {
        case .available:
            return nil
        case .missing(let kind):
            return "Missing \(kind.rawValue). Add it to Keychain for live provider testing."
        case .empty(let kind):
            return "\(kind.rawValue) exists but is empty. Update the Keychain value."
        case .unavailable:
            return "Credential lookup is currently unavailable."
        }
    }
}

@MainActor
@Observable
final class AppCredentialDebugState {
    private let compositionRoot: AppCompositionRoot
    private(set) var status: AppCredentialDebugStatus

    init(compositionRoot: AppCompositionRoot) {
        self.compositionRoot = compositionRoot
        self.status = compositionRoot.credentialDebugStatus()
    }

    func refresh() {
        status = compositionRoot.credentialDebugStatus()
    }

    #if DEBUG
    func saveGeminiAPIKey(_ value: String) throws {
        try compositionRoot.saveCredentialForLocalDevelopment(value, for: .geminiAPIKey)
        refresh()
    }

    func removeGeminiAPIKey() throws {
        try compositionRoot.deleteCredentialForLocalDevelopment(for: .geminiAPIKey)
        refresh()
    }
    #endif
}

struct AppRealtimeCredentialProvider: RealtimeCredentialProvider {
    private let keychainProvider: KeychainCredentialProvider
    private let logger = Logger(subsystem: "com.raceengineer", category: "Secrets")

    init(keychainProvider: KeychainCredentialProvider = KeychainCredentialProvider()) {
        self.keychainProvider = keychainProvider
    }

    func credential(for kind: CredentialKind) async throws -> String {
        let localKind: KeychainCredentialKind
        switch kind {
        case .geminiAPIKey:
            localKind = .geminiAPIKey
        case .geminiEphemeralToken:
            localKind = .geminiEphemeralToken
        }

        do {
            return try keychainProvider.credential(for: localKind)
        } catch let error as KeychainCredentialProviderError {
            switch error {
            case .missingCredential:
                logger.error("Credential missing for kind: \(kind.rawValue, privacy: .public)")
                throw CredentialError.missingCredential(kind: kind)
            case .emptyCredential:
                logger.error("Credential empty for kind: \(kind.rawValue, privacy: .public)")
                throw CredentialError.emptyCredential(kind: kind)
            case .keychainError(let status):
                logger.error("Keychain lookup failed for kind: \(kind.rawValue, privacy: .public), status: \(status, privacy: .public)")
                throw CredentialError.unavailable(reason: "Keychain status \(status)")
            }
        } catch {
            logger.error("Unexpected credential provider error for kind: \(kind.rawValue, privacy: .public)")
            throw CredentialError.unavailable(reason: "Unexpected credential provider error")
        }
    }
}

#if DEBUG
enum DevelopmentVoiceProxyConfiguration {
    static func baseURL(environment: [String: String], isSimulator: Bool) -> URL? {
        let configuredURL = environment["RACE_ENGINEER_PROXY_URL"]
        let value = configuredURL ?? (isSimulator ? "http://127.0.0.1:3004" : "")
        guard let components = URLComponents(string: value),
              let scheme = components.scheme,
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else {
            return nil
        }
        return components.url
    }
}
#endif

@MainActor
final class AppCompositionRoot {
    let keychainCredentialProvider: KeychainCredentialProvider
    let realtimeCredentialProvider: any RealtimeCredentialProvider
    let geminiLiveConfiguration: GeminiLiveConfiguration
    let geminiLiveCredentialResolver: GeminiLiveCredentialResolver

    init(
        keychainCredentialProvider: KeychainCredentialProvider = KeychainCredentialProvider(),
        geminiLiveConfiguration: GeminiLiveConfiguration = GeminiLiveConfiguration()
    ) {
        let realtimeCredentialProvider = AppRealtimeCredentialProvider(keychainProvider: keychainCredentialProvider)

        self.keychainCredentialProvider = keychainCredentialProvider
        self.realtimeCredentialProvider = realtimeCredentialProvider
        self.geminiLiveConfiguration = geminiLiveConfiguration
        self.geminiLiveCredentialResolver = GeminiLiveCredentialResolver(provider: realtimeCredentialProvider)
    }

    /// Interim non-realtime Gemini REST client (Path A); not the Gemini Live voice transport.
    func makeTuningAIClient() -> any TuningAIClient {
        GeminiTuningAIClient(
            credentialResolver: geminiLiveCredentialResolver,
            credentialConfiguration: geminiLiveConfiguration
        )
    }

    func makeLiveVoiceClient() -> any RealtimeVoiceClient {
        GeminiLiveVoiceClient(
            configuration: geminiLiveConfiguration,
            credentialResolver: geminiLiveCredentialResolver
        )
    }

    func makeProxyVoiceClient(
        baseURL: URL,
        authorizationHeader: String? = nil,
        raceSessionId: String? = nil
    ) -> any RealtimeVoiceClient {
        TrunkVoiceProxyClient(
            configuration: TrunkVoiceProxyConfiguration(
                baseURL: baseURL,
                authorizationHeader: authorizationHeader,
                raceSessionId: raceSessionId
            )
        )
    }

    func makeConfiguredProxyVoiceClient(raceSessionId: String? = nil) -> (any RealtimeVoiceClient)? {
        #if DEBUG
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        guard let baseURL = DevelopmentVoiceProxyConfiguration.baseURL(
            environment: ProcessInfo.processInfo.environment,
            isSimulator: isSimulator
        ) else {
            return nil
        }
        return makeProxyVoiceClient(
            baseURL: baseURL,
            authorizationHeader: "Bearer test-token",
            raceSessionId: raceSessionId
        )
        #else
        return nil
        #endif
    }

    func credentialDebugStatus() -> AppCredentialDebugStatus {
        let kind: CredentialKind = geminiLiveConfiguration.usesEphemeralToken ? .geminiEphemeralToken : .geminiAPIKey
        let localKind: KeychainCredentialKind = geminiLiveConfiguration.usesEphemeralToken ? .geminiEphemeralToken : .geminiAPIKey

        do {
            _ = try keychainCredentialProvider.credential(for: localKind)
            return .available
        } catch let error as KeychainCredentialProviderError {
            switch error {
            case .missingCredential:
                return .missing(kind: kind)
            case .emptyCredential:
                return .empty(kind: kind)
            case .keychainError:
                return .unavailable
            }
        } catch {
            return .unavailable
        }
    }

    #if DEBUG
    func saveCredentialForLocalDevelopment(_ value: String, for kind: KeychainCredentialKind) throws {
        try keychainCredentialProvider.save(value, for: kind)
    }

    func deleteCredentialForLocalDevelopment(for kind: KeychainCredentialKind) throws {
        try keychainCredentialProvider.deleteCredential(for: kind)
    }
    #endif
}
