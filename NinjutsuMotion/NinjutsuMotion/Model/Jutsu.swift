import Foundation

/// 発動までに結ぶ印の並びを持つ術。
///
/// 印の並びは五行相生から導く。十二支の五行配当も相生の順序も実在の体系なので、
/// 「どの印をどの順で結ぶか」をこちらで創作せずに説明できる。
/// 術の名前だけは自前の造語にしてある（特定作品の術名は使わない）。
nonisolated struct Jutsu: Sendable, Equatable, Identifiable {
    /// 並びの 1 手。
    struct Step: Sendable, Equatable, Identifiable {
        var seal: Seal
        /// 五行のどの気にあたるか。導出を画面で追えるようにするために持つ。
        var phase: String
        /// この印で求める手の形を、言葉で書いたもの。
        ///
        /// **絵（`SealArt`）ともども「伝統的に正しい形」ではなく「このアプリが求める形」。**
        /// 十二支の印の形は流派で異なり、出典の裏取りはまだ済んでいない
        /// （`NOTES/phase2-measurement.md` の宿題）。
        var instruction: String

        var id: String { seal.rawValue }
    }

    var id: String
    /// 画面表示用の英語名。
    var displayName: String
    /// この並びを五行から導いた理由。アプリの学びの部分なので画面に出す。
    var derivation: String
    var steps: [Step]
}

nonisolated extension Jutsu {
    /// 最初の術。土生金・金生水の相生をたどって水に至る 3 手。
    ///
    /// 3 つの形は「組んで握る／手のひらを合わせる／拳を突き合わせる」と散っていて、
    /// 手の向きも指の伸び方も互いに違う。見分けのつかない印を必須要素にしない。
    static let risingVeil = Jutsu(
        id: "rising-veil",
        displayName: String(localized: "Water Release — Rising Veil"),
        derivation: String(localized: "Earth bears metal, and metal bears water. Ram, Bird and Boar are the earth, metal and water signs of the zodiac, so weaving them in that order carries the Five Phases down to water."),
        steps: [
            Step(
                seal: .ram,
                phase: String(localized: "Earth"),
                instruction: String(localized: "Clasp your hands together and raise both index fingers, straight and side by side.")
            ),
            Step(
                seal: .bird,
                phase: String(localized: "Metal"),
                instruction: String(localized: "Press your palms together and point both index fingers up, curling the other fingers in against each other.")
            ),
            Step(
                seal: .boar,
                phase: String(localized: "Water"),
                instruction: String(localized: "Curl your fingers, press the knuckles together with the backs of your hands out, and tilt your hands apart into a V.")
            ),
        ]
    )
}
