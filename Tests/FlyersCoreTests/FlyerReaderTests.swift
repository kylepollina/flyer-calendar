import Foundation
import Testing
@testable import FlyersCore

private final class Reader: EventExtracting, @unchecked Sendable {
    var calls = 0
    var fails = false
    func extract(jpegs: [Data], context: PhotoContext, apiKey: String) async throws -> (ExtractionResult, TokenUsage) {
        calls += 1
        if fails { throw ExtractionError.temporary("busy") }
        return (ExtractionResult(isEventFlyer: true, events: []), TokenUsage(input: 0, output: 0))
    }
}

@Suite struct FlyerReaderTests {
    private let context = PhotoContext(takenOn: .today, coordinates: nil, codesByPhoto: [[]])

    private func reader(_ choice: FlyerReader.Choice, appleAvailable: Bool, appleFails: Bool = false) -> (FlyerReader, Reader, Reader) {
        let apple = Reader()
        apple.fails = appleFails
        let claude = Reader()
        return (FlyerReader(choice: choice, apple: apple, claude: claude, appleAvailable: { appleAvailable }), apple, claude)
    }

    @Test func automaticReadsWithAppleAndFallsBackToClaude() async throws {
        let (first, apple, claude) = reader(.automatic, appleAvailable: true)
        _ = try await first.extract(jpegs: [Data()], context: context, apiKey: "k")
        #expect(apple.calls == 1 && claude.calls == 0)

        let (failing, apple2, claude2) = reader(.automatic, appleAvailable: true, appleFails: true)
        _ = try await failing.extract(jpegs: [Data()], context: context, apiKey: "k")
        #expect(apple2.calls == 1 && claude2.calls == 1)
        // Without a key, Apple's error stands.
        await #expect(throws: ExtractionError.self) {
            _ = try await failing.extract(jpegs: [Data()], context: context, apiKey: "")
        }

        let (noApple, apple3, claude3) = reader(.automatic, appleAvailable: false)
        _ = try await noApple.extract(jpegs: [Data()], context: context, apiKey: "k")
        #expect(apple3.calls == 0 && claude3.calls == 1)
    }

    @Test func whatEachChoiceNeedsToRead() {
        #expect(reader(.automatic, appleAvailable: true).0.canRead(hasAPIKey: false))
        #expect(!reader(.automatic, appleAvailable: false).0.canRead(hasAPIKey: false))
        #expect(reader(.automatic, appleAvailable: false).0.canRead(hasAPIKey: true))
        #expect(!reader(.claude, appleAvailable: true).0.canRead(hasAPIKey: false))
        #expect(!reader(.appleIntelligence, appleAvailable: false).0.canRead(hasAPIKey: true))
        #expect(!reader(.automatic, appleAvailable: true).0.needsAPIKey)
        #expect(reader(.claude, appleAvailable: true).0.needsAPIKey)
    }
}
