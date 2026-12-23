import Foundation

/// 体験のチューニング値をここに集約する。
///
/// 散らばった定数ではなく一箇所にまとめてあるのは、あとから
/// 「保持時間スライダー」のようなアクセシビリティ設定を足すときに、
/// UI をこの構造体に束ねるだけで済むようにするため。
nonisolated struct TuningSettings: Sendable, Equatable {
    /// 印が「確定」するまで姿勢を保つ秒数。短いほど簡単だが誤爆しやすい。
    var sealHoldDuration: TimeInterval = 0.35

    /// 確定した印が解除されるまでの猶予。ちらつき防止のヒステリシス。
    var sealReleaseGrace: TimeInterval = 0.20

    /// 印として採用する最低信頼度。**印 1 つぶんの確からしさ**に効く。
    var minimumConfidence: Double = 0.6

    /// 特徴量に使う関節の最低信頼度。**関節 1 つぶんの確からしさ**に効く。
    ///
    /// `minimumConfidence` とは別物。あちらは「どの印に当てるか」の足切りで、
    /// こちらは「その関節の位置を信じるか」の足切り。
    ///
    /// Vision は見えていない関節も座標付きで返すので、床を置かずに特徴量を作ると、
    /// 隠れた指の曲がり具合を測ったことにしてしまい、値がフレームごとに飛ぶ。
    /// 重ね描き（`HandAuraOverlay`）もこの値で間引くので、**画面に出ている骨と
    /// 判定に使う骨が食い違わない**。
    var minimumJointConfidence: Double = 0.3

    /// ハンドポーズ検出を走らせる頻度。描画の 60fps とは意図的に分ける。
    var detectionsPerSecond: Double = 20

    static let `default` = TuningSettings()
}
