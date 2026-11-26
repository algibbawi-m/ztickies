import Foundation
import Testing
@testable import ZtickiesCore

/// The built-in voice model's manifest: one line per file (sha256, size, path), and what is wrong with a
/// folder of files measured against it.
@Suite struct ModelManifestTests {
    let text = """
        # Parakeet, a comment line
        aaaa 10 Encoder.mlmodelc/model.mil
        bbbb 200 Encoder.mlmodelc/weights/weight.bin

        cccc 3000 parakeet_vocab.json
        """

    @Test func threeGoodLinesGiveThreeEntriesAndTheirTotalSize() throws {
        let manifest = try ModelManifest(parsing: text)
        #expect(manifest.entries.count == 3)
        #expect(manifest.entries[1] == ModelManifest.Entry(sha256: "bbbb", size: 200, path: "Encoder.mlmodelc/weights/weight.bin"))
        #expect(manifest.totalSize == 3210)
    }

    @Test func aLineWithoutThreeFieldsThrows() {
        #expect(throws: ModelManifest.ParseError.self) { try ModelManifest(parsing: "aaaa 10\n") }
        #expect(throws: ModelManifest.ParseError.self) { try ModelManifest(parsing: "aaaa ten file.bin\n") }
    }

    @Test func allFilesFoundIsNoProblem() throws {
        let manifest = try ModelManifest(parsing: text)
        let found: [String: Int64] = ["Encoder.mlmodelc/model.mil": 10, "Encoder.mlmodelc/weights/weight.bin": 200,
                                      "parakeet_vocab.json": 3000]
        #expect(manifest.problems(found: found) == [])
    }

    @Test func anAbsentFileIsMissing() throws {
        let manifest = try ModelManifest(parsing: text)
        let found: [String: Int64] = ["Encoder.mlmodelc/model.mil": 10, "parakeet_vocab.json": 3000]
        #expect(manifest.problems(found: found) == [.missing("Encoder.mlmodelc/weights/weight.bin")])
    }

    @Test func aFileOfTheWrongSizeIsNamed() throws {
        let manifest = try ModelManifest(parsing: text)
        let found: [String: Int64] = ["Encoder.mlmodelc/model.mil": 10, "Encoder.mlmodelc/weights/weight.bin": 199,
                                      "parakeet_vocab.json": 3000]
        #expect(manifest.problems(found: found) == [.wrongSize("Encoder.mlmodelc/weights/weight.bin", expected: 200, found: 199)])
    }

    @Test func anExtraFileIsIgnored() throws {
        let manifest = try ModelManifest(parsing: text)
        let found: [String: Int64] = ["Encoder.mlmodelc/model.mil": 10, "Encoder.mlmodelc/weights/weight.bin": 200,
                                      "parakeet_vocab.json": 3000, ".DS_Store": 6148]
        #expect(manifest.problems(found: found) == [])
    }

    // MARK: Where a manifest's files come from (model-picker plan, task A2)

    /// The built-in model's header, exactly as App/Resources/parakeet-tdt-0.6b-v2.manifest has it.
    static let v2Header = """
        # Parakeet TDT 0.6B V2, Core ML conversion, the built-in voice model.
        # Source: https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml
        # Revision: ee09c569f73759e6d44c9bd16766f477b2b36d39
        # Licence: CC BY 4.0 (model by NVIDIA, https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2)
        """

    static func source(_ line: String, revision: String = "ee09c569f73759e6d44c9bd16766f477b2b36d39") throws -> ModelManifest.Source? {
        try ModelManifest(parsing: "# Source: \(line)\n# Revision: \(revision)\n").source
    }

    @Test func anEmptyTextHasNoEntriesAndNoSource() throws {
        let manifest = try ModelManifest(parsing: "")
        #expect(manifest.entries.isEmpty)
        #expect(manifest.source == nil)
    }

    @Test func aSourceOnAnotherHostIsNone() throws {
        #expect(try Self.source("https://example.com/FluidInference/parakeet-tdt-0.6b-v2-coreml") == nil)
        #expect(try Self.source("http://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml") == nil)
        #expect(try Self.source("https://huggingface.co.example.com/FluidInference/parakeet") == nil)
        #expect(try Self.source("https://huggingface.co/FluidInference") == nil)
    }

    @Test func aRevisionOf39Or41LettersOrWithCapitalsIsNone() throws {
        let repo = "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml"
        #expect(try Self.source(repo, revision: "ee09c569f73759e6d44c9bd16766f477b2b36d3") == nil)
        #expect(try Self.source(repo, revision: "ee09c569f73759e6d44c9bd16766f477b2b36d39a") == nil)
        #expect(try Self.source(repo, revision: "EE09C569F73759E6D44C9BD16766F477B2B36D39") == nil)
        #expect(try ModelManifest(parsing: "# Source: \(repo)\n").source == nil)
    }

    @Test func aFolderAfterTheRepoIsKept() throws {
        let source = try Self.source("https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/bark-3.0-clean")
        #expect(source == ModelManifest.Source(repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml", folder: "bark-3.0-clean",
                                               revision: "ee09c569f73759e6d44c9bd16766f477b2b36d39"))
    }

    @Test func aPathOutsideTheModelFolderThrows() {
        for path in ["../x", "/x", "a/../b", "a/..", ".."] {
            #expect(throws: ModelManifest.ParseError.self) { try ModelManifest(parsing: "aaaa 10 \(path)\n") }
        }
    }

    @Test func twoDotsInsideANameAreFine() throws {
        let manifest = try ModelManifest(parsing: "aaaa 10 a/b..c\n")
        #expect(manifest.entries.map(\.path) == ["a/b..c"])
    }

    @Test func aFilesCountThatIsNotTheEntriesThrows() throws {
        let three = "aaaa 1 a\nbbbb 2 b\ncccc 3 c\n"
        #expect(throws: ModelManifest.ParseError.self) { try ModelManifest(parsing: "# Files: 2, total 6 bytes.\n" + three) }
        #expect(throws: ModelManifest.ParseError.self) { try ModelManifest(parsing: "# Files: 4, total 6 bytes.\n" + three) }
        #expect(try ModelManifest(parsing: "# Files: 3, total 6 bytes.\n" + three).entries.count == 3)
    }

    @Test func theBuiltInHeaderNamesItsRepoAndRevision() throws {
        let source = try ModelManifest(parsing: Self.v2Header).source
        #expect(source == ModelManifest.Source(repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml", folder: "",
                                               revision: "ee09c569f73759e6d44c9bd16766f477b2b36d39"))
    }

    /// The committed manifest files, read from the repository.
    static func committed(_ name: String) throws -> ModelManifest {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("App/Resources/\(name).manifest")
        return try ModelManifest(parsing: String(contentsOf: url, encoding: .utf8))
    }

    @Test func theCommittedManifestsParseWithTheirTotals() throws {
        let v2 = try Self.committed("parakeet-tdt-0.6b-v2")
        #expect(v2.entries.count == 21)
        #expect(v2.totalSize == 464_413_247)
        #expect(v2.source?.repo == "FluidInference/parakeet-tdt-0.6b-v2-coreml")
        let ultra = try Self.committed("parakeet-ultra")
        #expect(ultra.entries.count == 18)
        #expect(ultra.totalSize == 632_162_964)
        #expect(ultra.source == ModelManifest.Source(repo: "FluidInference/parakeet-ultra-coreml", folder: "",
                                                     revision: "95eaa59a39d4394f047a4dc5cce480388a60d1b6"))
    }
}
