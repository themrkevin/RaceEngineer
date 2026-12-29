import Foundation
import Security

enum KeychainCredentialKind: String, Sendable, CaseIterable {
    case geminiAPIKey = "GEMINI_API_KEY"
    case geminiEphemeralToken = "GEMINI_EPHEMERAL_TOKEN"

    var serviceName: String {
        "RaceEngineer.\(rawValue)"
    }
}

enum KeychainCredentialProviderError: Error, Sendable, Equatable {
    case missingCredential(kind: KeychainCredentialKind)
    case emptyCredential(kind: KeychainCredentialKind)
    case keychainError(status: OSStatus)
}

struct KeychainCredentialQuery: Sendable, Equatable {
    let service: String
    let account: String
}

enum KeychainCredentialLookupResult: Sendable, Equatable {
    case found(Data)
    case failure(OSStatus)
}

protocol KeychainCredentialAccessing: Sendable {
    func credentialData(matching query: KeychainCredentialQuery) -> KeychainCredentialLookupResult
    func addCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus
    func updateCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus
    func deleteCredential(matching query: KeychainCredentialQuery) -> OSStatus
}

struct SystemKeychainCredentialAccessor: KeychainCredentialAccessing {
    func credentialData(matching query: KeychainCredentialQuery) -> KeychainCredentialLookupResult {
        var attributes = baseAttributes(for: query)
        attributes[kSecReturnData] = true
        attributes[kSecMatchLimit] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)

        guard status == errSecSuccess else {
            return .failure(status)
        }

        guard let data = item as? Data else {
            return .failure(errSecDecode)
        }

        return .found(data)
    }

    func addCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus {
        var attributes = baseAttributes(for: query)
        attributes[kSecValueData] = data
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    func updateCredentialData(_ data: Data, matching query: KeychainCredentialQuery) -> OSStatus {
        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data,
        ]
        return SecItemUpdate(baseAttributes(for: query) as CFDictionary, attributesToUpdate as CFDictionary)
    }

    func deleteCredential(matching query: KeychainCredentialQuery) -> OSStatus {
        SecItemDelete(baseAttributes(for: query) as CFDictionary)
    }

    private func baseAttributes(for query: KeychainCredentialQuery) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: query.service,
            kSecAttrAccount: query.account,
        ]
    }
}

struct KeychainCredentialProvider: Sendable {
    static let localDevelopmentAccount = "local-development"

    private let keychainAccessor: any KeychainCredentialAccessing

    init(keychainAccessor: any KeychainCredentialAccessing = SystemKeychainCredentialAccessor()) {
        self.keychainAccessor = keychainAccessor
    }

    func credential(for kind: KeychainCredentialKind) throws -> String {
        switch keychainAccessor.credentialData(matching: query(for: kind)) {
        case .failure(errSecItemNotFound):
            throw KeychainCredentialProviderError.missingCredential(kind: kind)
        case .failure(let status):
            throw KeychainCredentialProviderError.keychainError(status: status)
        case .found(let data):
            return try decodedCredential(from: data, kind: kind)
        }
    }

    func save(_ value: String, for kind: KeychainCredentialKind) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainCredentialProviderError.emptyCredential(kind: kind)
        }

        guard let data = trimmed.data(using: .utf8) else {
            throw KeychainCredentialProviderError.keychainError(status: errSecDecode)
        }

        let query = query(for: kind)
        let updateStatus = keychainAccessor.updateCredentialData(data, matching: query)

        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            let addStatus = keychainAccessor.addCredentialData(data, matching: query)
            guard addStatus == errSecSuccess else {
                throw KeychainCredentialProviderError.keychainError(status: addStatus)
            }
        default:
            throw KeychainCredentialProviderError.keychainError(status: updateStatus)
        }
    }

    func deleteCredential(for kind: KeychainCredentialKind) throws {
        let status = keychainAccessor.deleteCredential(matching: query(for: kind))
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainCredentialProviderError.keychainError(status: status)
        }
    }

    private func query(for kind: KeychainCredentialKind) -> KeychainCredentialQuery {
        KeychainCredentialQuery(
            service: kind.serviceName,
            account: Self.localDevelopmentAccount
        )
    }

    private func decodedCredential(from data: Data, kind: KeychainCredentialKind) throws -> String {
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainCredentialProviderError.keychainError(status: errSecDecode)
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainCredentialProviderError.emptyCredential(kind: kind)
        }

        return trimmed
    }
}