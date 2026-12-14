import Foundation

/// Persistent settings for the Manager browser.
public struct CustomBrowserPage: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var url: URL?
    public var proxyID: UUID?
    public var subscriptionID: UUID?
    public var nodeName: String?
    public var useSystemProxy: Bool?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        url: URL?,
        proxyID: UUID? = nil,
        subscriptionID: UUID? = nil,
        nodeName: String? = nil,
        useSystemProxy: Bool? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.proxyID = proxyID
        self.subscriptionID = subscriptionID
        self.nodeName = nodeName
        self.useSystemProxy = useSystemProxy
        self.createdAt = createdAt
    }

    /// The transient Profile shape used for persistent WebKit data and outbound configuration.
    public var browserProfile: Profile {
        Profile(
            id: id,
            name: name,
            mode: .persistent,
            proxyID: proxyID,
            createdAt: createdAt,
            startURL: url,
            subscriptionID: subscriptionID,
            nodeName: nodeName,
            allowsAgentAccess: false
        )
    }

    public func validate() throws {
        try browserProfile.validate()
        if useSystemProxy == true, proxyID != nil || subscriptionID != nil {
            throw CustomBrowserPageValidationError.conflictingOutbound
        }
        if let url, url.host?.isEmpty != false { throw CustomBrowserPageValidationError.missingHost }
    }
}

extension CustomBrowserPage: ValidatableRecord {}

public enum CustomBrowserPageValidationError: Error {
    case missingHost
    case conflictingOutbound
}
