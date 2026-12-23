import Foundation

/// 印 1 種類分のテンプレート。**値は実測から作る。**
///
/// 中心値と許容幅という形にしているのは、Phase 2 の計測で得た分布から
/// そのまま作れるようにするため。中心は中央値、許容幅は四分位範囲などから決める。
nonisolated struct SealTemplate: Codable, Sendable, Equatable {
    var seal: Seal
    /// 特徴量名 → 中心値。`SealFeatures.flattened()` と同じ名前を使う。
    var center: [String: Double]
    /// 特徴量名 → 許容幅。この幅の内側なら距離に効かない。
    var tolerance: [String: Double]
    /// 特徴量名 → 重み。省略時は 1。判別に効く特徴を重くする。
    var weight: [String: Double]?
}

/// テンプレート一式。
///
/// **現時点では空。** どの印が判別できるかは実測前に決めないという方針なので、
/// 中身はバンドルの `SealTemplates.json` から読む。ファイルが無い・空のうちは
/// 分類器は何も返さない（でっち上げた値で動かすより、何も返さないほうが正しい）。
nonisolated struct SealTemplateLibrary: Codable, Sendable, Equatable {
    var templates: [SealTemplate]

    static let empty = SealTemplateLibrary(templates: [])

    /// 判定に使う印。テンプレートがある印だけがゲーム本編に出られる。
    var recognizableSeals: [Seal] { templates.map(\.seal) }

    /// バンドルから読む。無ければ空を返す（例外にしない。カメラ無しでも遊べるのと同じ理由）。
    static func loadFromBundle(_ bundle: Bundle = .main) -> SealTemplateLibrary {
        guard let url = bundle.url(forResource: "SealTemplates", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let library = try? JSONDecoder().decode(SealTemplateLibrary.self, from: data) else {
            return .empty
        }
        return library
    }
}

/// 特徴量をテンプレートに照合して印を当てる。
///
/// 学習モデルを使わず手書きの幾何照合にしているのは、データセットが要らず、
/// 挙動を説明でき、そして**この型だけを単体テストできる**ため。
nonisolated struct SealClassifier: Sendable {
    var library: SealTemplateLibrary
    /// この距離を超えたら「該当なし」とする。小さいほど厳しい。
    var maximumDistance: Double

    /// 観測に無い特徴を飛ばして照合するとき、そろっていてほしい重みの割合。
    ///
    /// 印は指が重なる形ばかりで、どの印でもいくつかの特徴は隠れる。全部そろうまで
    /// 照合しないと本編でいつまでも当たらない。かといって 1 つ 2 つ見えただけで
    /// 照合すると、たまたま合った印に当たってしまう。わずかしか写っていない手は
    /// どの印にも「はみ出していない」ので、何にでも当たるため。
    ///
    /// 見るのは形の特徴がそろっているかだけ。手の数そのものは別口のゲートで弾く。
    ///
    /// **包絡（`envelope.*`）もこの計算から外す。** 包絡は関節が 3 点あれば出るので、
    /// 入れてしまうと指がほとんど見えていない手でも割合が上がってゲートを通り、
    /// 「形の特徴がそろっているか」という問いが別物にすり替わる。
    /// 包絡は距離にだけ効かせて、どの印に当てるかの見分けに働かせる。
    static let minimumCoverage = 0.6

    init(library: SealTemplateLibrary, maximumDistance: Double = 1.0) {
        self.library = library
        self.maximumDistance = maximumDistance
    }

    struct Match: Sendable, Equatable {
        var seal: Seal
        /// 0...1。1 に近いほどテンプレートに合っている。
        var confidence: Double
    }

    /// 最も近い印を返す。テンプレートが無い、または距離が遠すぎる場合は nil。
    func classify(_ features: SealFeatures) -> Match? {
        match(for: features.flattened())
    }

    /// 平らにした特徴量から直接照合する。
    ///
    /// `classify` から分けてあるのは、特徴量の計算と照合を別々にテストするため。
    /// こちらは任意の特徴量を与えられるので、テンプレートの境界の挙動を直接確かめられる。
    func match(for values: [String: Double]) -> Match? {
        guard !library.templates.isEmpty, !values.isEmpty else { return nil }

        var best: (template: SealTemplate, distance: Double)?
        for template in library.templates {
            guard let distance = Self.distance(from: values, to: template) else { continue }
            if let current = best, current.distance <= distance { continue }
            best = (template, distance)
        }

        guard let best, best.distance <= maximumDistance else { return nil }
        // 距離 0 で確信度 1、上限距離で 0 になるように素直に写す。
        return Match(
            seal: best.template.seal,
            confidence: 1 - (best.distance / maximumDistance)
        )
    }

    /// テンプレートからの重み付き距離。
    ///
    /// 許容幅の内側は 0 として扱い、はみ出した分だけを許容幅で割って足す。
    ///
    /// **観測に無い特徴は数に入れない。** 0 として足すと、隠れている特徴が
    /// 「ぴったり合っている」ことになり、隠れるほど距離が縮んで、見えていない印に
    /// 当たってしまう。平均は観測できた特徴だけで取る。そのかわり、見えた重みが
    /// `minimumCoverage` に満たないフレームは照合不能として nil を返す。
    static func distance(from values: [String: Double], to template: SealTemplate) -> Double? {
        // 手の数は「どれくらい近いか」ではなく「足りているか」。平均の 1 項に薄めると、
        // 特徴が数十ある中で 1/N にしかならず、両手の印に片手で当たりうる。
        // 隠れて減ることはあっても増えることはないので、下回っていたら弾く。
        if let expected = template.center[SealFeatures.handCountKey] {
            // 中心は中央値なので、お手本で片手と両手が混ざると 1.5 になる。切り下げて
            // 緩いほうに倒す。「両手でないと当たらない」を黙って決めると、片手でしか
            // 写らなかった人に行き止まりを作る。
            //
            // 効くのは中心が整数でないときだけ＝お手本のフレームが偶数件で半々のとき。
            // 両手で安定して撮れていれば中心は 2 になり、ここは素通りする。
            //
            // 多いぶんは認める。片手しか写らなかった印に本編で両手が来ても弾かない
            // （余分な手の特徴はテンプレートに無いので、照合には効かない）。
            guard let observed = values[SealFeatures.handCountKey],
                  observed >= expected.rounded(.down) else { return nil }
        }

        var total = 0.0
        var observedWeight = 0.0
        // そろい具合は関節由来の特徴だけで測る。包絡はほぼ毎フレーム観測できるので、
        // 混ぜると割合が底上げされてゲートの意味が変わる。
        var landmarkObserved = 0.0
        var landmarkExpected = 0.0
        var envelopeObserved = 0.0
        var envelopeExpected = 0.0

        // 手の数は上で見たので、平均からは外す。
        for (name, center) in template.center where name != SealFeatures.handCountKey {
            let weight = template.weight?[name] ?? 1
            let isEnvelope = name.hasPrefix(SealFeatures.envelopeKeyPrefix)
            if isEnvelope { envelopeExpected += weight } else { landmarkExpected += weight }

            guard let value = values[name] else { continue }

            let tolerance = template.tolerance[name] ?? 0
            let excess = max(0, abs(value - center) - tolerance)
            // 許容幅が 0 のときは差をそのまま使う（ゼロ除算を避ける）。
            let normalized = tolerance > 0 ? excess / tolerance : excess
            total += weight * normalized
            observedWeight += weight
            if isEnvelope { envelopeObserved += weight } else { landmarkObserved += weight }
        }

        // 関節由来の特徴が 1 つも入っていないテンプレートは、包絡だけで測る。
        // ここで弾くと、指がどうしても読めない印が永久に当たらなくなる（行き止まり）。
        let coverageExpected = landmarkExpected > 0 ? landmarkExpected : envelopeExpected
        let coverageObserved = landmarkExpected > 0 ? landmarkObserved : envelopeObserved

        guard coverageExpected > 0,
              coverageObserved / coverageExpected >= minimumCoverage,
              observedWeight > 0 else { return nil }
        // 平均を観測できた重みで割るので、キーの少ないテンプレートは少数の特徴だけで
        // 距離が決まり、`maximumDistance` の意味がテンプレートごとに少しずれる。
        // いまの 3 種はどれも同じ経路（お手本登録）で作られてキー数が近いので放置する。
        // 術を増やしてキー数が揃わなくなったら、未観測の重みに罰則を足すか、
        // 距離が同程度なら観測できた割合が高いほうを採る、のどちらかで決める。
        return total / observedWeight
    }
}
