import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("SealLibraryStore")
struct SealLibraryStoreTests {

    /// 毎回まっさらな置き場所を作り、テストが終わったら消す。本物の保存領域は触らない。
    private func withStore(_ body: (SealLibraryStore) throws -> Void) throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(SealLibraryStore(url: directory.appendingPathComponent("TaughtSeals.json")))
    }

    private func measurement(_ seal: Seal, center: Double) -> SealMeasurement {
        SealMeasurement(
            seal: seal,
            frameCount: 30,
            usableFrameCount: 30,
            center: ["straightness.index": center],
            spread: ["straightness.index": 0.05]
        )
    }

    @Test("版の付いていない古いファイルは、空で読まれて消える")
    func discardsAFileWithoutASchema() throws {
        try withStore { store in
            // 版が付く前の形式（集計の配列がそのまま入っている）。
            let legacy = try JSONEncoder().encode([measurement(.ram, center: 0.9)])
            try legacy.write(to: store.url, options: .atomic)

            #expect(store.load().isEmpty, "古い特徴量で測った集計を読んでしまっている")
            #expect(FileManager.default.fileExists(atPath: store.url.path) == false)
        }
    }

    @Test("版の違うファイルは、空で読まれて消える")
    func discardsAFileFromAnotherSchema() throws {
        try withStore { store in
            // 黙って使うと、古い中心値のまま照合し続けて「直したのに当たらない」になる。
            let payload: [String: Any] = [
                "featureSchema": SealLibraryStore.featureSchema - 1,
                "measurements": []
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            try data.write(to: store.url, options: .atomic)

            #expect(store.load().isEmpty)
            #expect(FileManager.default.fileExists(atPath: store.url.path) == false)
        }
    }

    @Test("いまの版で書いたものは読み戻せる")
    func keepsWhatTheCurrentSchemaWrote() throws {
        try withStore { store in
            store.save([measurement(.boar, center: 0.4)])

            let written = try JSONSerialization.jsonObject(
                with: Data(contentsOf: store.url)
            ) as? [String: Any]
            #expect(written?["featureSchema"] as? Int == SealLibraryStore.featureSchema)
            #expect(store.load() == [measurement(.boar, center: 0.4)])
        }
    }

    @Test("何も無いところからは空で始まる")
    func startsEmpty() throws {
        try withStore { store in
            #expect(store.load().isEmpty)
        }
    }

    @Test("書いたものがそのまま戻る")
    func keepsWhatWasSaved() throws {
        try withStore { store in
            let saved = [measurement(.ram, center: 0.9), measurement(.bird, center: 0.2)]

            store.save(saved)
            #expect(store.load() == saved)
        }
    }

    @Test("覚えるたびに上書きできる")
    func overwritesOnEverySave() throws {
        try withStore { store in
            store.save([measurement(.ram, center: 0.9)])
            store.save([measurement(.ram, center: 0.9), measurement(.bird, center: 0.2)])

            #expect(store.load().map(\.seal) == [.ram, .bird])
        }
    }

    @Test("空を書くと覚えていない状態に戻る")
    func forgetsEverythingWhenNothingIsTaught() throws {
        try withStore { store in
            store.save([measurement(.ram, center: 0.9)])

            // 撮り直しで覚えた印が空になったときの経路。
            store.save([])
            #expect(store.load().isEmpty)
        }
    }

    @Test("読めないファイルを抱え込まず、空で始めて撮り直せる")
    func recoversFromAnUnreadableFile() throws {
        try withStore { store in
            try Data("not json".utf8).write(to: store.url)

            #expect(store.load().isEmpty)
            // 壊れたファイルを残すと、次に開いても同じところで失敗し続ける。
            #expect(FileManager.default.fileExists(atPath: store.url.path) == false)
        }
    }
}
