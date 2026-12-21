// HandRecorder と SeparabilityAnalyzer は開発ビルド限定なので、
// Release 構成でもこのファイルがコンパイルできるように囲む。
#if DEBUG
import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("HandRecording")
struct HandRecordingTests {

    @Test("記録した関節は JSON を往復しても一致する")
    func recordingSurvivesJSONRoundTrip() throws {
        let recorder = HandRecorder(label: .tiger, note: "明るい室内 / 正面")
        recorder.append(hands: [SyntheticHand.make()], at: 100.0)
        recorder.append(hands: [SyntheticHand.make(curl: [.index: 0.5])], at: 100.05)
        #expect(recorder.frameCount == 2)

        let decoded = try HandRecorder.decode(recorder.encoded())
        #expect(decoded.label == .tiger)
        #expect(decoded.note == "明るい室内 / 正面")
        #expect(decoded.frames.count == 2)
        // 1 フレーム目を基準に、経過時間へ直して記録される。
        #expect(decoded.frames[0].time == 0)
        #expect(abs(decoded.frames[1].time - 0.05) < 0.0001)
        #expect(decoded.frames[0].hands[0].joints[.wrist] != nil)
    }

    @Test("関節は JSON のオブジェクトとして読める形で書かれる")
    func jointsEncodeAsObject() throws {
        // CodingKeyRepresentable を付けていないと、キーと値が交互に並ぶ配列になって
        // 記録を人が読めなくなる。そこを固定する。
        let recorder = HandRecorder(label: .horse)
        recorder.append(hands: [SyntheticHand.make()], at: 0)
        let text = try #require(String(data: try recorder.encoded(), encoding: .utf8))
        #expect(text.contains("\"wrist\""))
        #expect(text.contains("\"middleMCP\""))
    }

}
#endif
