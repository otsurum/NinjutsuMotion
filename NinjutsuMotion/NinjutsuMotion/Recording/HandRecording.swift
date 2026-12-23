import Foundation

// 記録と再生は開発用の経路なので、提出するビルドには入れない。
#if DEBUG
/// 実機で撮った関節の記録。
///
/// **Phase 2 の肝はこれ。** 印ごとにこの形で撮っておけば、
/// 特徴量の分離度の集計も、分類器のテストも、ゲーム進行の確認も、
/// カメラ無しのシミュレータだけで回せるようになる。
nonisolated struct HandRecording: Codable, Sendable, Equatable {
    struct Frame: Codable, Sendable, Equatable {
        /// 記録開始からの経過秒。
        var time: TimeInterval
        var hands: [HandSample]
    }

    /// 何の印を撮ったか。分離度の集計で正解ラベルとして使う。
    var label: Seal?
    /// 撮影条件のメモ（照明・角度など）。分離度が悪かったときの手がかりにする。
    var note: String
    var recordedAt: Date
    var frames: [Frame]

    init(label: Seal?, note: String = "", recordedAt: Date = Date(), frames: [Frame] = []) {
        self.label = label
        self.note = note
        self.recordedAt = recordedAt
        self.frames = frames
    }

    /// 各フレームの特徴量。分離度の集計はこれを突き合わせて行う。
    ///
    /// 床を引数で受けるのは、**撮り直さずに床を変えて測り直せる**ようにするため。
    /// 記録には素の信頼度がそのまま入っているので、Mac 側で値を振って比べられる。
    func features(minimumJointConfidence: Double) -> [SealFeatures] {
        frames.map {
            SealFeatures(samples: $0.hands, minimumJointConfidence: minimumJointConfidence)
        }
    }
}

/// 記録を貯めて書き出す。
///
/// 実機で印を撮るときだけ使う開発用の道具で、体験の本筋には出てこない。
nonisolated final class HandRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recording: HandRecording
    private var startTime: TimeInterval?

    init(label: Seal?, note: String = "") {
        recording = HandRecording(label: label, note: note)
    }

    func append(hands: [HandSample], at time: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        let start = startTime ?? time
        startTime = start
        recording.frames.append(HandRecording.Frame(time: time - start, hands: hands))
    }

    var frameCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recording.frames.count
    }

    /// JSON にして返す。保存先の決定は呼び出し側に任せる。
    func encoded() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(recording)
    }

    static func decode(_ data: Data) throws -> HandRecording {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(HandRecording.self, from: data)
    }
}
#endif
