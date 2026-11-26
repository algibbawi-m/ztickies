import Testing
@testable import ZtickiesCore

/// The voice models Ztickies knows (model-picker plan, task A2): the built-in model, one to download, and
/// Apple's engine, in that order.
@Suite struct VoiceModelsTests {
    @Test func theCatalogIsBuiltInThenUltraThenApple() {
        #expect(VoiceModels.catalog.map(\.kind) == [.parakeetV2, .parakeetUltra, .apple])
        #expect(VoiceModels.catalog.map(\.place) == [.bundled, .download, .system])
        #expect(VoiceModels.catalog.map(\.manifest) == ["parakeet-tdt-0.6b-v2", "parakeet-ultra", nil])
    }

    @Test func everyEngineKindIsInTheCatalogOnce() {
        for kind in SpeechEngineKind.allCases {
            #expect(VoiceModels.catalog.filter { $0.kind == kind }.count == 1)
        }
        #expect(VoiceModels.entry(.parakeetUltra)?.manifest == "parakeet-ultra")
    }

    @Test func everyDownloadEntrysManifestHasASource() throws {
        let downloads = VoiceModels.catalog.filter { $0.place == .download }
        #expect(!downloads.isEmpty)
        for entry in downloads {
            let name = try #require(entry.manifest)
            #expect(try ModelManifestTests.committed(name).source != nil, "\(name) has no source")
        }
    }
}
