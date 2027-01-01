import Darwin
import Foundation
import FleetlightCore

struct FleetConfigurationLoadResult {
    let configuration: FleetConfiguration
    let notice: String?
}

enum FleetConfigurationStore {
    private static let maximumConfigurationBytes = 256 * 1024

    static var directoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fleetlight Public", isDirectory: true)
    }

    static var configurationURL: URL {
        directoryURL.appendingPathComponent("fleet.json")
    }

    static var backupURL: URL {
        directoryURL.appendingPathComponent("fleet.json.backup")
    }

    private static var legacyConfigurationURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fleetlight", isDirectory: true)
            .appendingPathComponent("fleet.json")
    }

    static func loadOrCreate() -> FleetConfigurationLoadResult {
        do {
            let isFirstIsolatedLaunch = !FileManager.default.fileExists(atPath: configurationURL.path)
                && FileManager.default.fileExists(atPath: legacyConfigurationURL.path)
            let url = try ensureConfigurationExists()
            return FleetConfigurationLoadResult(
                configuration: try load(from: url),
                notice: isFirstIsolatedLaunch
                    ? "Public data now uses Fleetlight Public. Legacy Fleetlight data was not imported automatically; review it before copying any configuration."
                    : nil
            )
        } catch {
            let primaryError = error
            if let version = try? configurationVersion(at: configurationURL),
               version > FleetConfiguration.currentVersion {
                return FleetConfigurationLoadResult(
                    configuration: .default,
                    notice: "fleet.json uses newer schema version \(version) and was left unchanged. Update Fleetlight to manage machines."
                )
            }
            do {
                let recovered = try load(from: backupURL)
                let rejectedURL = try preserveInvalidPrimary()
                try write(recovered, backingUpExistingConfiguration: false)
                return FleetConfigurationLoadResult(
                    configuration: recovered,
                    notice: "fleet.json was restored from its last verified backup; preserved the rejected file as \(rejectedURL.lastPathComponent)"
                )
            } catch {
                return FleetConfigurationLoadResult(
                    configuration: .default,
                    notice: "fleet.json could not be loaded: \(primaryError.localizedDescription)"
                )
            }
        }
    }

    static func load() throws -> FleetConfiguration {
        try load(from: ensureConfigurationExists())
    }

    static func save(_ configuration: FleetConfiguration) throws {
        try write(configuration, backingUpExistingConfiguration: true)
    }

    @discardableResult
    static func ensureConfigurationExists() throws -> URL {
        try ensureDirectory()
        if !FileManager.default.fileExists(atPath: configurationURL.path) {
            try write(.default, backingUpExistingConfiguration: false)
        } else {
            try ensureSafeRegularFile(at: configurationURL)
            try setPrivatePermissions(on: configurationURL)
        }
        return configurationURL
    }

    private static func write(
        _ configuration: FleetConfiguration,
        backingUpExistingConfiguration: Bool
    ) throws {
        let errors = configuration.validationErrors
        guard errors.isEmpty else {
            throw ConfigurationError.invalid(errors.joined(separator: "; "))
        }

        try ensureDirectory()
        if backingUpExistingConfiguration,
           FileManager.default.fileExists(atPath: configurationURL.path),
           let version = try? configurationVersion(at: configurationURL),
           version > FleetConfiguration.currentVersion {
            throw ConfigurationError.newerVersion(version)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(configuration)
        guard data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }

        // Validate the exact bytes before touching the current configuration.
        let encodedConfiguration = try decodeValidated(data)
        guard encodedConfiguration == configuration else {
            throw ConfigurationError.readbackMismatch
        }

        var previousData: Data?
        if FileManager.default.fileExists(atPath: configurationURL.path) {
            try ensureSafeRegularFile(at: configurationURL)
            let attributes = try FileManager.default.attributesOfItem(atPath: configurationURL.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0, size <= maximumConfigurationBytes else {
                throw ConfigurationError.invalidSize(size)
            }
            previousData = try Data(contentsOf: configurationURL, options: .mappedIfSafe)
            if backingUpExistingConfiguration,
               let previousData,
               (try? decodeValidated(previousData)) == nil {
                _ = try preserveInvalidPrimary(data: previousData)
            }
        }

        if backingUpExistingConfiguration,
           let previousData,
           (try? decodeValidated(previousData)) != nil {
            try atomicWrite(previousData, to: backupURL)
        }

        do {
            try atomicWrite(data, to: configurationURL)
            let readback = try load(from: configurationURL)
            guard readback == configuration else {
                throw ConfigurationError.readbackMismatch
            }
        } catch {
            if let previousData {
                try? atomicWrite(previousData, to: configurationURL)
            } else {
                try? FileManager.default.removeItem(at: configurationURL)
            }
            throw error
        }
    }

    private static func atomicWrite(_ data: Data, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try ensureSafeRegularFile(at: url)
        }
        try data.write(to: url, options: [.atomic])
        try ensureSafeRegularFile(at: url)
        try setPrivatePermissions(on: url)
    }

    private static func load(from url: URL) throws -> FleetConfiguration {
        try ensureSafeRegularFile(at: url)
        return try decodeValidated(Data(contentsOf: url, options: .mappedIfSafe))
    }

    private static func configurationVersion(at url: URL) throws -> Int {
        try ensureSafeRegularFile(at: url)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty, data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }
        struct VersionEnvelope: Decodable { let version: Int }
        return try JSONDecoder().decode(VersionEnvelope.self, from: data).version
    }

    private static func preserveInvalidPrimary(data suppliedData: Data? = nil) throws -> URL {
        try ensureSafeRegularFile(at: configurationURL)
        let data = try suppliedData ?? Data(contentsOf: configurationURL, options: .mappedIfSafe)
        guard !data.isEmpty, data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }
        let suffix = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let url = directoryURL.appendingPathComponent("fleet.json.invalid-\(suffix)")
        try atomicWrite(data, to: url)
        guard try Data(contentsOf: url) == data else { throw ConfigurationError.readbackMismatch }
        return url
    }

    private static func decodeValidated(_ data: Data) throws -> FleetConfiguration {
        guard !data.isEmpty, data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }
        let configuration = try JSONDecoder().decode(FleetConfiguration.self, from: data)
        let errors = configuration.validationErrors
        guard errors.isEmpty else {
            throw ConfigurationError.invalid(errors.joined(separator: "; "))
        }
        return configuration
    }

    private static func ensureDirectory() throws {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let values = try directoryURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let owner = try FileManager.default.attributesOfItem(atPath: directoryURL.path)[.ownerAccountID]
            as? NSNumber
        guard values.isDirectory == true,
              values.isSymbolicLink != true,
              owner?.uint32Value == getuid() else {
            throw ConfigurationError.unsafeFile(directoryURL.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
    }

    private static func ensureSafeRegularFile(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let owner = try FileManager.default.attributesOfItem(atPath: url.path)[.ownerAccountID]
            as? NSNumber
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              owner?.uint32Value == getuid() else {
            throw ConfigurationError.unsafeFile(url.path)
        }
    }

    private static func setPrivatePermissions(on url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private enum ConfigurationError: LocalizedError {
    case invalid(String)
    case invalidSize(Int)
    case newerVersion(Int)
    case readbackMismatch
    case unsafeFile(String)

    var errorDescription: String? {
        switch self {
        case let .invalid(detail):
            "Invalid configuration: \(detail)"
        case let .invalidSize(bytes):
            "Invalid configuration size: \(bytes) bytes"
        case let .newerVersion(version):
            "fleet.json uses newer schema version \(version); update Fleetlight before changing machines"
        case .readbackMismatch:
            "The saved configuration did not pass verification"
        case let .unsafeFile(path):
            "Refusing to use a symbolic link or non-regular file at \(path)"
        }
    }
}
