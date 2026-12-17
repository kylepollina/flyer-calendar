import Foundation

/// What reads flyers: Apple Intelligence, Claude with your own key, or Apple Intelligence with
/// Claude as the backup. Both apps use it, so they read the same way.
public struct FlyerReader: EventExtracting {
    public enum Choice: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Apple Intelligence when this device has it, and Claude when it can't read a photo or
        /// isn't available, if there's a key.
        case automatic
        case appleIntelligence
        case claude

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .appleIntelligence: return "Apple Intelligence"
            case .claude: return "Claude (your API key)"
            }
        }
    }

    public var choice: Choice
    private let apple: EventExtracting
    private let claude: EventExtracting
    private let appleAvailable: @Sendable () -> Bool

    public init(choice: Choice) {
        self.init(
            choice: choice, apple: AppleIntelligenceReader(model: .cloud), claude: AnthropicClient(),
            appleAvailable: { AppleIntelligenceReader.status.isAvailable }
        )
    }

    init(choice: Choice, apple: EventExtracting, claude: EventExtracting, appleAvailable: @escaping @Sendable () -> Bool) {
        self.choice = choice
        self.apple = apple
        self.claude = claude
        self.appleAvailable = appleAvailable
    }

    /// Only Claude on its own needs the key before scanning can start.
    public var needsAPIKey: Bool { choice == .claude }

    /// Whether flyers can be read on this device now, given whether there's a key.
    public func canRead(hasAPIKey: Bool) -> Bool {
        switch choice {
        case .claude: return hasAPIKey
        case .appleIntelligence: return appleAvailable()
        case .automatic: return hasAPIKey || appleAvailable()
        }
    }

    public func extract(jpegs: [Data], context: PhotoContext, apiKey: String) async throws -> (ExtractionResult, TokenUsage) {
        switch choice {
        case .claude:
            return try await claude.extract(jpegs: jpegs, context: context, apiKey: apiKey)
        case .appleIntelligence:
            return try await apple.extract(jpegs: jpegs, context: context, apiKey: "")
        case .automatic:
            guard appleAvailable() else {
                guard !apiKey.isEmpty else {
                    throw ExtractionError.outOfCredit("Apple Intelligence isn't available on this device. Add a Claude API key in Settings to read flyers.")
                }
                return try await claude.extract(jpegs: jpegs, context: context, apiKey: apiKey)
            }
            do {
                return try await apple.extract(jpegs: jpegs, context: context, apiKey: "")
            } catch {
                // Over Apple's quota, offline, or a photo Apple's model couldn't read: Claude tries
                // it when there's a key. Without one, Apple's answer stands.
                guard !apiKey.isEmpty else { throw error }
                return try await claude.extract(jpegs: jpegs, context: context, apiKey: apiKey)
            }
        }
    }
}
