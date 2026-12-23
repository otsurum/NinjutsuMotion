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
        let smallPinch = try #require(small.thumbIndexPinch)
        let largePinch = try #require(large.thumbIndexPinch)
        #expect(abs(smallPinch - largePinch) < 0.001)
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

    // MARK: - 信頼度の床

    @Test("信頼度の低い関節は特徴量に入らない")
    func lowConfidenceJointsAreIgnored() throws {
        var hand = SyntheticHand.make()
        // 人差し指だけ、Vision が「見えていない」と言っている状態にする。
        for name in Finger.index.chain {
            hand.joints[name]?.confidence = 0.1
        }

        let withoutFloor = try #require(HandFeatures(hand))
        #expect(withoutFloor.straightness[.index] != nil, "床なしなら素通りする")

        let withFloor = try #require(HandFeatures(hand, minimumJointConfidence: 0.3))
        #expect(withFloor.straightness[.index] == nil)
        // 人差し指を含む組も落ちる。残った組の番号はずれない。
        #expect(withFloor.adjacentSpread[0] == nil)
        #expect(withFloor.adjacentSpread[2] != nil)
    }

    @Test("手首の信頼度が低ければ、手として扱わない")
    func lowConfidenceWristYieldsNoFeatures() {
        // 信じられない手首で正規化すると、すべての距離が巻き添えで狂う。
        var hand = SyntheticHand.make()
        hand.joints[.wrist]?.confidence = 0.1
        #expect(HandFeatures(hand, minimumJointConfidence: 0.3) == nil)
    }

    @Test("手首の信頼度が低い手とは handSeparation を出さない")
    func separationGoesThroughTheFloor() {
        var left = SyntheticHand.make(chirality: .left, origin: CGPoint(x: 0.4, y: 0.2))
        let right = SyntheticHand.make(chirality: .right, origin: CGPoint(x: 0.6, y: 0.2))
        left.joints[.wrist]?.confidence = 0.1

        #expect(SealFeatures(samples: [left, right], minimumJointConfidence: 0.3)
            .handSeparation == nil)
    }

    // MARK: - 途中まで取れた指

    @Test("指先が隠れていても、根元までで straightness を測る")
    func measuresFingersWithHiddenTips() throws {
        // 両手を密着させる印は、奥の指から先端が隠れる。先端が 1 つ欠けただけで
        // 手ごと捨てていたころは、ここで特徴量が作れずリングが動かなかった。
        var hand = SyntheticHand.make(curl: [.index: 0.8])
        for finger in Finger.allCases {
            hand.joints[finger.tip] = nil
        }
        let features = try #require(HandFeatures(hand))

        let curled = try #require(features.straightness[.index])
        let straight = try #require(features.straightness[.middle])
        #expect(curled < straight, "根元までで測っても、握った指は伸ばした指より小さい")
        // 先端どうしの距離は測れないので、pinch は照合から外れる。
        #expect(features.thumbIndexPinch == nil)
    }

    @Test("関節が 2 つしか取れない指は測らない")
    func refusesAFingerWithTwoJoints() throws {
        var hand = SyntheticHand.make()
        hand.joints[.indexDIP] = nil
        hand.joints[.indexTip] = nil
        let features = try #require(HandFeatures(hand))

        // 2 点では直線距離と実長が必ず一致し、曲がり具合が常に 1 になる。
        #expect(features.straightness[.index] == nil)
        #expect(features.straightness[.middle] != nil)
    }

    // MARK: - 左右の振り分け

    @Test("両手は chirality ではなく画像内の位置で左右を決める")
    func twoHandsAreAssignedByPosition() {
        // 密着させると Vision の左右判定が入れ替わる。入れ替わるたびに
        // left.* / right.* の名前が丸ごと移ると、テンプレートから外れる。
        let atLeft = SyntheticHand.make(chirality: .right, origin: CGPoint(x: 0.45, y: 0.2))
        let atRight = SyntheticHand.make(chirality: .left, origin: CGPoint(x: 0.55, y: 0.2))

        let assigned = SealFeatures.assign([atLeft, atRight], minimumJointConfidence: 0)
        #expect(assigned.left?.joint(.wrist)?.x == 0.45)
        #expect(assigned.right?.joint(.wrist)?.x == 0.55)

        // 渡す順番が変わっても同じ側に入る。
        let swapped = SealFeatures.assign([atRight, atLeft], minimumJointConfidence: 0)
        #expect(swapped.left?.joint(.wrist)?.x == 0.45)
        #expect(swapped.right?.joint(.wrist)?.x == 0.55)
    }

    @Test("手が 1 つのときは chirality で左右を決める")
    func oneHandIsAssignedByChirality() {
        // 比べる相手がいないので、位置では決まらない。
        let right = SealFeatures.assign(
            [SyntheticHand.make(chirality: .right, origin: CGPoint(x: 0.2, y: 0.2))],
            minimumJointConfidence: 0
        )
        #expect(right.left == nil)
        #expect(right.right != nil)

        let left = SealFeatures.assign(
            [SyntheticHand.make(chirality: .left, origin: CGPoint(x: 0.8, y: 0.2))],
            minimumJointConfidence: 0
        )
        #expect(left.left != nil)
        #expect(left.right == nil)
    }

    // MARK: - 包絡

    @Test("手が写っていれば包絡も出る。写っていなければ出ない")
    func envelopeFollowsTheHands() {
        #expect(SealFeatures(samples: []).envelope == nil)
        #expect(SealFeatures(samples: [SyntheticHand.make()]).envelope != nil)
    }

    @Test("包絡は flattened に envelope. の名前で入る")
    func envelopeIsFlattenedUnderItsOwnPrefix() {
        let values = SealFeatures(samples: [SyntheticHand.make()]).flattened()
        let envelopeKeys = values.keys.filter { $0.hasPrefix(SealFeatures.envelopeKeyPrefix) }
        #expect(envelopeKeys.contains(SealFeatures.envelopeKeyPrefix + "elongation"))
        #expect(envelopeKeys.contains(SealFeatures.envelopeKeyPrefix + "compactness"))
    }
}
