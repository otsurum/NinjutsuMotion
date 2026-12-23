import Foundation

/// 関節の観測から印の保持状況までを受け持つ。
///
/// `actor` にして画面から切り離してあるのは、特徴量の計算・テンプレート照合・
/// テンプレート JSON の読み込みをメインアクターから外すため。
/// 画面は結果だけを受け取る。
actor SealRecognizer {
    /// 1 フレーム分の結果。
    ///
    /// 特徴量も一緒に返すのは、お手本登録（`SealTeacher`）がこれを貯めてテンプレートを作るため。
    /// 判定のために計算済みなので、返すだけなら追加の計算は起きない。
    nonisolated struct Observation: Sendable, Equatable {
        var features: SealFeatures
        var output: SealStabilizer.Output
    }

    private let settings: TuningSettings
    private var classifier: SealClassifier
    private var stabilizer: SealStabilizer
    private let minimumConfidence: Double

    init(settings: TuningSettings) {
        // 読み込みは `prepare()` で行う。初期化時に同期 I/O を踏まないため。
        self.settings = settings
        classifier = SealClassifier(library: .empty)
        stabilizer = SealStabilizer(settings: settings)
        minimumConfidence = settings.minimumConfidence
    }

    /// テンプレートを読み込む。検出を始める前に 1 度だけ呼ぶ。
    ///
    /// 同梱の `SealTemplates.json` はまだ無いので、いまは空が返る。
    /// 本編はお手本登録（`install(_:)`）で入るテンプレートで動く。
    func prepare() {
        classifier = SealClassifier(library: .loadFromBundle())
    }

    /// お手本から作ったテンプレートを差し込む。
    ///
    /// 保持のゲートも入れ替える。前のテンプレートで進みかけていた判定を
    /// 持ち越すと、本編の 1 手目が始まる前に確定してしまう。
    func install(_ library: SealTemplateLibrary) {
        classifier = SealClassifier(library: library)
        stabilizer = SealStabilizer(settings: settings)
    }

    #if DEBUG
    /// 判定に使える印。お手本を登録するまでは空。
    var recognizableSeals: [Seal] { classifier.library.recognizableSeals }
    #endif

    /// 1 フレーム分を処理して、特徴量と印の保持状況を返す。
    func process(samples: [HandSample], at time: TimeInterval) -> Observation {
        let features = SealFeatures(
            samples: samples,
            minimumJointConfidence: settings.minimumJointConfidence
        )
        let match = classifier.classify(features)
        let candidate = (match?.confidence ?? 0) >= minimumConfidence ? match?.seal : nil
        return Observation(features: features, output: stabilizer.ingest(candidate, at: time))
    }
}
