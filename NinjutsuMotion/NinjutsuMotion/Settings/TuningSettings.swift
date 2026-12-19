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

    /// 印として採用する最低信頼度。
    var minimumConfidence: Double = 0.6

    /// ハンドポーズ検出を走らせる頻度。描画の 60fps とは意図的に分ける。
    var detectionsPerSecond: Double = 20

    static let `default` = TuningSettings()
}
