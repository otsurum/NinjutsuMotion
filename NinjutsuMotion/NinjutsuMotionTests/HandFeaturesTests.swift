import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("HandFeatures")
struct HandFeaturesTests {

    @Test("伸ばした指は straightness が 1 に近く、握った指は明確に下がる")
    func straightnessSeparatesExtendedFromCurled() throws {
        let open = try #require(HandFeatures(SyntheticHand.make()))
        let fist = try #require(HandFeatures(SyntheticHand.make(
            curl: Dictionary(uniqueKeysWithValues: Finger.allCases.map { ($0, 1.0) })
        )))

        for finger in Finger.allCases {
            let extended = try #require(open.straightness[finger])
            let curled = try #require(fist.straightness[finger])
            #expect(extended > 0.95, "\(finger) を伸ばした状態の straightness が低すぎる: \(extended)")
            #expect(curled < 0.7, "\(finger) を握った状態の straightness が高すぎる: \(curled)")
            #expect(extended - curled > 0.25, "\(finger) の伸展と屈曲の差が小さすぎる")
        }
    }

    @Test("手の大きさが変わっても straightness は変わらない")
    func straightnessIsScaleInvariant() throws {
        let small = try #require(HandFeatures(SyntheticHand.make(curl: [.index: 0.5], scale: 0.1)))
        let large = try #require(HandFeatures(SyntheticHand.make(curl: [.index: 0.5], scale: 0.4)))

        for finger in Finger.allCases {
            let a = try #require(small.straightness[finger])
            let b = try #require(large.straightness[finger])
            #expect(abs(a - b) < 0.001, "\(finger) がスケールで変化した: \(a) vs \(b)")
        }
        #expect(abs(small.thumbIndexPinch - large.thumbIndexPinch) < 0.001)
    }

    @Test("指が隠れていても、見えている指だけで特徴量を作る")
    func survivesHiddenFingers() throws {
        // 手を組む印では、奥の手の指がまとめて隠れる。
        let hand = SyntheticHand.make(hiding: [.ring, .little, .thumb])
        let features = try #require(HandFeatures(hand))

        #expect(features.straightness[.index] != nil)
        #expect(features.straightness[.middle] != nil)
        #expect(features.straightness[.ring] == nil)
        // 隠れた指を含む組は入らない。残った組の番号はずれない。
        #expect(features.adjacentSpread[1] != nil, "人差し指と中指の組が落ちている")
        #expect(features.adjacentSpread[2] == nil)
        #expect(features.adjacentSpread[3] == nil)
    }

    @Test("指が隠れても、指の開きの名前は繰り上がらない")
    func spreadNamesDoNotShiftWhenAFingerIsHidden() {
        // 親指が隠れると、親指と人差し指の組（0 番）だけが落ちる。
        // 配列の添字で名前を付けていたころは、ここで 1 番以降が繰り上がり、
        // 別の組の値として照合されていた。
        let values = SealFeatures(samples: [SyntheticHand.make(hiding: [.thumb])]).flattened()
        #expect(values["right.spread.0"] == nil)
        #expect(values["right.spread.1"] != nil)
        #expect(values["right.spread.2"] != nil)
        #expect(values["right.spread.3"] != nil)
    }

    @Test("測れた指が 1 本だけなら、手として扱わない")
    func rejectsASingleMeasurableFinger() {
        let hand = SyntheticHand.make(hiding: [.index, .ring, .little, .thumb])
        #expect(HandFeatures(hand) == nil)
    }

    @Test("手を回転させても straightness と指の開きは変わらない")
    func straightnessIsRotationInvariant() throws {
        let upright = try #require(HandFeatures(SyntheticHand.make(curl: [.ring: 0.6])))
        let tilted = try #require(HandFeatures(SyntheticHand.make(curl: [.ring: 0.6], rotation: 0.9)))

        for finger in Finger.allCases {
            let a = try #require(upright.straightness[finger])
            let b = try #require(tilted.straightness[finger])
            #expect(abs(a - b) < 0.001, "\(finger) が回転で変化した: \(a) vs \(b)")
        }
        #expect(upright.adjacentSpread.keys.sorted() == tilted.adjacentSpread.keys.sorted())
        for (pair, a) in upright.adjacentSpread {
            let b = try #require(tilted.adjacentSpread[pair])
            #expect(abs(a - b) < 0.001, "指の開きが回転で変化した: \(a) vs \(b)")
        }
    }

    @Test("palmAngle は回転に追従する（向きを見るための特徴なので不変ではない）")
    func palmAngleFollowsRotation() throws {
        let upright = try #require(HandFeatures(SyntheticHand.make()))
        let tilted = try #require(HandFeatures(SyntheticHand.make(rotation: 0.5)))
        #expect(abs((tilted.palmAngle - upright.palmAngle) - 0.5) < 0.001)
    }

    @Test("手首か中指の付け根が無ければ特徴量を作らない")
    func missingAnchorsYieldNoFeatures() {
        var sample = SyntheticHand.make()
        sample.joints[.wrist] = nil
        #expect(HandFeatures(sample) == nil)
    }

    @Test("両手が揃ったときだけ handSeparation が出る")
    func separationNeedsBothHands() {
        let right = SyntheticHand.make(chirality: .right, origin: CGPoint(x: 0.6, y: 0.2))
        let left = SyntheticHand.make(chirality: .left, origin: CGPoint(x: 0.4, y: 0.2))

        #expect(SealFeatures(samples: [right]).handSeparation == nil)
        #expect(SealFeatures(samples: [right]).handCount == 1)

        let both = SealFeatures(samples: [right, left])
        #expect(both.handCount == 2)
        #expect(both.handSeparation != nil)
    }

    @Test("離した両手のほうが handSeparation が大きい")
    func separationGrowsWithDistance() throws {
        func separation(gap: Double) throws -> Double {
            let features = SealFeatures(samples: [
                SyntheticHand.make(chirality: .right, origin: CGPoint(x: 0.5 + gap / 2, y: 0.2)),
                SyntheticHand.make(chirality: .left, origin: CGPoint(x: 0.5 - gap / 2, y: 0.2))
            ])
            return try #require(features.handSeparation)
        }
        #expect(try separation(gap: 0.3) > separation(gap: 0.05))
    }
}
