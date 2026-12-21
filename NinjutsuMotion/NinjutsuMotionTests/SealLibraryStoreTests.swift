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
