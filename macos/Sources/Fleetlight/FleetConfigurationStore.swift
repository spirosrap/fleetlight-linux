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
            .appendingPathComponent("Fleetlight", isDirectory: true)
    }

    static var configurationURL: URL {
        directoryURL.appendingPathComponent("fleet.json")
    }

    static var backupURL: URL {
        directoryURL.appendingPathComponent("fleet.json.backup")
    }

    static func loadOrCreate() -> FleetConfigurationLoadResult {
        do {
            try prepareDirectory()
            guard FileManager.default.fileExists(atPath: configurationURL.path) else {
                try save(FleetConfiguration.default)
                return FleetConfigurationLoadResult(configuration: .default, notice: nil)
            }

            do {
                let configuration = try load(from: configurationURL)
                try enforcePrivatePermissions(on: configurationURL)
                return FleetConfigurationLoadResult(configuration: configuration, notice: nil)
            } catch let primaryError {
                if let version = try? configurationVersion(at: configurationURL),
                   version > FleetConfiguration.currentVersion {
                    return FleetConfigurationLoadResult(
                        configuration: .default,
                        notice: "fleet.json uses newer schema version \(version) and was left unchanged. Update Fleetlight to manage machines."
                    )
                }
                if FileManager.default.fileExists(atPath: backupURL.path),
                   let recovered = try? load(from: backupURL) {
                    let rejectedURL = try preserveInvalidPrimary()
                    try enforcePrivatePermissions(on: backupURL)
                    try write(recovered, to: configurationURL)
                    return FleetConfigurationLoadResult(
                        configuration: recovered,
                        notice: "Recovered fleet.json from its last valid backup; preserved the rejected file as \(rejectedURL.lastPathComponent)"
                    )
                }
                return FleetConfigurationLoadResult(
                    configuration: .default,
                    notice: "fleet.json is invalid; using safe built-in machines without overwriting it: \(primaryError.localizedDescription)"
                )
            }
        } catch {
            return FleetConfigurationLoadResult(
                configuration: .default,
                notice: "fleet.json could not be prepared; using safe built-in machines: \(error.localizedDescription)"
            )
        }
    }

    static func load() throws -> FleetConfiguration {
        try prepareDirectory()
        guard FileManager.default.fileExists(atPath: configurationURL.path) else {
            try save(.default)
            return .default
        }
        let configuration = try load(from: configurationURL)
        try enforcePrivatePermissions(on: configurationURL)
        return configuration
    }

    @discardableResult
    static func ensureConfigurationExists() throws -> URL {
        _ = try load()
        return configurationURL
    }

    static func save(_ configuration: FleetConfiguration) throws {
        try validate(configuration)
        try prepareDirectory()

        if FileManager.default.fileExists(atPath: configurationURL.path),
           let version = try? configurationVersion(at: configurationURL),
           version > FleetConfiguration.currentVersion {
            throw ConfigurationError.newerVersion(version)
        }

        var previous: Data?
        if FileManager.default.fileExists(atPath: configurationURL.path) {
            try ensureSafeRegularFile(at: configurationURL)
            let attributes = try FileManager.default.attributesOfItem(atPath: configurationURL.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0, size <= maximumConfigurationBytes else {
                throw ConfigurationError.invalidSize(size)
            }
            previous = try Data(contentsOf: configurationURL, options: [.mappedIfSafe])
            if (try? load(from: configurationURL)) != nil {
                if let previous { try write(previous, to: backupURL) }
            } else {
                _ = try preserveInvalidPrimary(data: previous)
            }
        }

        do {
            try write(configuration, to: configurationURL)
            let readback = try load(from: configurationURL)
            guard readback == configuration else { throw ConfigurationError.readbackMismatch }
        } catch {
            if let previous {
                try? write(previous, to: configurationURL)
            } else if FileManager.default.fileExists(atPath: configurationURL.path) {
                try? FileManager.default.removeItem(at: configurationURL)
            }
            throw error
        }
    }

    private static func load(from url: URL) throws -> FleetConfiguration {
        try ensureSafeRegularFile(at: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(size)
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let configuration: FleetConfiguration
        do {
            configuration = try JSONDecoder().decode(FleetConfiguration.self, from: data)
        } catch {
            throw ConfigurationError.unreadable(error.localizedDescription)
        }
        try validate(configuration)
        return configuration
    }

    private static func configurationVersion(at url: URL) throws -> Int {
        try ensureSafeRegularFile(at: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(size)
        }
        struct VersionEnvelope: Decodable { let version: Int }
        return try JSONDecoder().decode(
            VersionEnvelope.self,
            from: Data(contentsOf: url, options: [.mappedIfSafe])
        ).version
    }

    private static func preserveInvalidPrimary(data suppliedData: Data? = nil) throws -> URL {
        try ensureSafeRegularFile(at: configurationURL)
        let data = try suppliedData ?? Data(contentsOf: configurationURL, options: [.mappedIfSafe])
        guard !data.isEmpty, data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }
        let suffix = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let url = directoryURL.appendingPathComponent("fleet.json.invalid-\(suffix)")
        try write(data, to: url)
        guard try Data(contentsOf: url) == data else { throw ConfigurationError.readbackMismatch }
        return url
    }

    private static func validate(_ configuration: FleetConfiguration) throws {
        let errors = configuration.validationErrors
        guard errors.isEmpty else {
            throw ConfigurationError.invalid(errors.joined(separator: "; "))
        }
        let encoded = try encodedData(for: configuration)
        guard encoded.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(encoded.count)
        }
    }

    private static func encodedData(for configuration: FleetConfiguration) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(configuration)
    }

    private static func write(_ configuration: FleetConfiguration, to url: URL) throws {
        try write(try encodedData(for: configuration), to: url)
    }

    private static func write(_ data: Data, to url: URL) throws {
        guard data.count <= maximumConfigurationBytes else {
            throw ConfigurationError.invalidSize(data.count)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            try ensureSafeRegularFile(at: url)
        }
        try data.write(to: url, options: [.atomic])
        try ensureSafeRegularFile(at: url)
        try enforcePrivatePermissions(on: url)
    }

    private static func prepareDirectory() throws {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let values = try directoryURL.resourceValues(forKeys: [
            .isDirectoryKey,
            .isSymbolicLinkKey,
        ])
        let owner = try FileManager.default.attributesOfItem(atPath: directoryURL.path)[.ownerAccountID]
            as? NSNumber
        guard values.isDirectory == true,
              values.isSymbolicLink != true,
              owner?.uint32Value == getuid() else {
            throw ConfigurationError.unsafeFile(directoryURL.path)
        }
        guard chmod(directoryURL.path, mode_t(S_IRWXU)) == 0 else {
            throw ConfigurationError.permissions(directoryURL.lastPathComponent)
        }
    }

    private static func ensureSafeRegularFile(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ])
        let owner = try FileManager.default.attributesOfItem(atPath: url.path)[.ownerAccountID]
            as? NSNumber
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              owner?.uint32Value == getuid() else {
            throw ConfigurationError.unsafeFile(url.path)
        }
    }

    private static func enforcePrivatePermissions(on url: URL) throws {
        guard chmod(url.path, mode_t(S_IRUSR | S_IWUSR)) == 0 else {
            throw ConfigurationError.permissions(url.lastPathComponent)
        }
    }
}

private enum ConfigurationError: LocalizedError {
    case invalid(String)
    case invalidSize(Int)
    case newerVersion(Int)
    case permissions(String)
    case readbackMismatch
    case unreadable(String)
    case unsafeFile(String)

    var errorDescription: String? {
        switch self {
        case let .invalid(detail):
            "Invalid configuration: \(detail)"
        case let .invalidSize(bytes):
            "Invalid configuration size: \(bytes) bytes"
        case let .newerVersion(version):
            "fleet.json uses newer schema version \(version); update Fleetlight before changing machines"
        case let .permissions(name):
            "Could not secure \(name) for this user only"
        case .readbackMismatch:
            "The saved configuration did not pass verification"
        case let .unreadable(detail):
            "Configuration JSON could not be decoded: \(detail)"
        case let .unsafeFile(path):
            "Refusing to use a symbolic link, non-regular file, or file owned by another user at \(path)"
        }
    }
}
