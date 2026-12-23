import Foundation
import os

/// 覚えた印をこの端末に残す。
///
/// 1 つ覚えるたびに書き出すのは、**練習の途中で閉じても続きから始められるようにする**ため。
/// 3 種そろうまで何も残さない作りだと、2 種まで覚えた人が最初からやり直すことになる。
///
/// 残すのは集計（`SealMeasurement`）だけで、生の特徴量も画像も残さない。
/// テンプレートも分離度の検査もこの集計から出るので、これだけあれば再開できる。
nonisolated struct SealLibraryStore: Sendable {
    private static let logger = Logger(subsystem: "com.sealweaver.NinjutsuMotion", category: "SealLibraryStore")

    /// 書き出し先。
    let url: URL

    /// いまの特徴量の版。
    ///
    /// `SealFeatures.flattened()` が出す**名前か、その計算**を変えたら上げる。
    /// 上げ忘れると、古い中心値のまま照合し続けて「直したのに当たらない」になる。
    /// 版を上げた回: 2 — 関節に信頼度の床を入れ、指の鎖を途中まででも測るようにし、
    /// 包絡（`envelope.*`）を足し、左右の振り分けを画像内の位置に変えた。
    static let featureSchema = 2

    /// ファイルの中身。版と集計を一緒に持つ。
    private nonisolated struct Payload: Codable {
        var featureSchema: Int
        var measurements: [SealMeasurement]
    }

    /// 端末の保存領域に置く。場所が取れないときは nil を返し、保存なしで続ける
    /// （保存できないことは遊べない理由にしない）。
    ///
    /// `fileManager` は置き場所を決めるためだけに受け取る。読み書きには
    /// `FileManager.default` を使う（`FileManager` は `Sendable` ではないので持ち回らない）。
    init?(fileManager: FileManager = .default) {
        guard let directory = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            Self.logger.notice("No application support directory; taught seals will not be kept.")
            return nil
        }
        self.init(url: directory.appendingPathComponent("TaughtSeals.json"))
    }

    /// 置き場所を指定して作る。テストで本物の保存領域を汚さないために要る。
    init(url: URL) {
        self.url = url
    }

    /// 前に覚えた印を読む。無い・壊れている・版が古いときは空で始める。
    func load() -> [SealMeasurement] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        do {
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            // 古い特徴量で測った集計は、いまの名前と噛み合わない。黙って使うと
            // 古い中心値で照合し続けることになるので、捨てて撮り直してもらう。
            guard payload.featureSchema == Self.featureSchema else {
                Self.logger.notice("Taught seals were measured with feature schema \(payload.featureSchema, privacy: .public); starting over.")
                try? FileManager.default.removeItem(at: url)
                return []
            }
            return payload.measurements
        } catch {
            // 読めないファイルを抱えたままだと毎回同じところで失敗する。捨てて撮り直してもらう。
            // 版が付く前の配列だけのファイルもここに来る。
            Self.logger.notice("Could not read taught seals; starting over. \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            return []
        }
    }

    /// いま覚えている印を書き出す。
    ///
    /// 「覚えている内容をそのまま映す」1 本にしてある。撮り直しで覚えた印が
    /// 空になったときも、空を書けば次に開いたとき覚えていない状態で始まる。
    func save(_ measurements: [SealMeasurement]) {
        do {
            let data = try JSONEncoder().encode(
                Payload(featureSchema: Self.featureSchema, measurements: measurements)
            )
            try data.write(to: url, options: .atomic)
        } catch {
            // 書けなくても進行は止めない。次に開いたとき撮り直しになるだけ。
            Self.logger.notice("Could not keep taught seals. \(error.localizedDescription, privacy: .public)")
        }
    }
}
