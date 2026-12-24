import SwiftUI

/// 画面の分岐点。
///
/// カメラの状態（映っているか）と、術の進行（どこまで結べたか）の 2 つで切り替える。
/// 進行そのものの判断は `WeaveRun` にあり、ここは置き場所を決めるだけ。
struct RootView: View {
    @State private var camera = CameraController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera.state {
            case .idle, .preparing:
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)

            case .running:
                cameraLayer
                effectLayer
                WeaveStageView(camera: camera, cameraNotice: nil)

            case .unavailable(let reason):
                // カメラが使えなくても行き止まりにしない。理由を見せたうえで、
                // 同じ進行を画面の操作だけで最後まで通せるようにする。
                effectLayer
                WeaveStageView(camera: camera, cameraNotice: reason)
            }
        }
        .task { await camera.begin() }
        .onChange(of: scenePhase) { _, phase in
            // `.inactive` では止めない。通知バナーや Control Center で
            // 一瞬出るだけなので、止めるとプレビューがちらつく。
            switch phase {
            case .background:
                camera.suspend()
            case .active:
                Task { await camera.resume() }
            default:
                break
            }
        }
        #if DEBUG
        .overlay(alignment: .topTrailing) { DeveloperTools(camera: camera) }
        #endif
        .statusBarHidden()
    }

    /// プレビューと骨格は safe area を無視して映像に合わせる。
    /// HUD はそのさらに上に、safe area を守って重ねる
    /// （ノッチや Dynamic Island に文字が潜り込まないように）。
    private var cameraLayer: some View {
        CameraPreviewView(session: camera.session.captureSession) { angle in
            camera.updateRotation(angle)
        }
        .ignoresSafeArea()
        .overlay {
            HandAuraOverlay(
                hands: camera.hands,
                sourceAspect: camera.sourceAspect,
                // 判定と同じ床で間引く。食い違っていると、画面には見えている骨が
                // 判定では無いことになり、「映っているのに進まない」が説明できない。
                minimumConfidence: camera.settings.minimumJointConfidence
            )
                .ignoresSafeArea()
        }
    }

    /// 術が成立したときだけ流れる演出。
    @ViewBuilder
    private var effectLayer: some View {
        if case .complete = camera.run.stage {
            JutsuEffectView()
                .ignoresSafeArea()
        }
    }
}

/// 進行に合わせた案内の置き場所。
private struct WeaveStageView: View {
    let camera: CameraController
    /// カメラが使えない理由。使えているなら nil。
    let cameraNotice: CameraController.UnavailableReason?

    private var run: WeaveRun { camera.run }

    var body: some View {
        VStack(spacing: 16) {
            if let barPhase {
                SealSequenceBar(
                    steps: run.jutsu.steps,
                    completedCount: run.completedCount,
                    phase: barPhase
                )
            }

            Spacer(minLength: 0)
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .foregroundStyle(.white)
    }

    /// 帯を出す段階かどうかと、そのときの言い分け。
    /// 紹介のあいだは出さない（印はカードの中に並んでいる）。
    private var barPhase: SealSequenceBar.Phase? {
        switch run.stage {
        case .teaching, .taught: .learning
        case .weaving, .complete: .weaving
        case .briefing, .teachingStalled: nil
        }
    }

    /// お手本登録の見出し。いま何を待っているかで言い分ける。
    ///
    /// 時間切れの案内（`teachingStalled`）は 90 秒たたないと出ない。そこまで
    /// 「リングが 0 のまま」しか手がかりが無いと、手が映っていないのか形が違うのかが
    /// 分からないまま待たされる。
    private var teachingHeadline: String {
        switch run.teachingHint {
        case .lookingForHands:
            String(localized: "I cannot see your hands yet. Hold them up in front of the camera.")
        case .holding:
            String(localized: "Hold this seal so I can learn how your hands make it.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch run.stage {
        case .briefing:
            BriefingCard(
                jutsu: run.jutsu,
                cameraNotice: cameraNotice,
                taughtCount: run.taughtCount,
                onBegin: camera.beginTeaching,
                onTeachAgain: camera.teachEverySealAgain,
                onWeaveByHand: camera.weaveByHand
            )

        case .teaching(let index):
            if let step = run.currentStep {
                SealGuideCard(
                    step: step,
                    progress: run.teachingProgress,
                    progressCaption: String(localized: "learning"),
                    headline: teachingHeadline,
                    // お手本の段階にも抜け道を残す。フレームが 1 枚も届かない
                    // （別のアプリにカメラを取られた、セッションが中断した）ときは
                    // 時間切れの案内そのものが出ないので、ボタンだけが頼りになる。
                    onWeaveByHand: camera.weaveByHand
                )
                .id(index)
            }

        case .taught(let index):
            if let step = run.currentStep {
                SealLearnedCard(step: step, onContinue: camera.continueTeaching)
                    .id(index)
            }

        case .teachingStalled(let failure):
            TeachingStalledCard(
                failure: failure,
                onRetry: camera.retryTeaching,
                onWeaveByHand: camera.weaveByHand
            )

        case .weaving(let index):
            if let step = run.currentStep {
                SealGuideCard(
                    step: step,
                    progress: run.holdProgress,
                    progressCaption: String(localized: "holding"),
                    headline: String(localized: "Weave this seal and hold it."),
                    mismatch: run.mismatch,
                    // カメラの有無によらず残す。手が使えない人にも、
                    // カメラが見失ったときにも、ここが唯一の抜け道になる。
                    onWeaveByHand: camera.completeCurrentSealByHand
                )
                .id(index)
            }

        case .complete:
            CompletionCard(jutsu: run.jutsu, onAgain: camera.restartWeaving)
        }
    }
}

/// 術と印の並びの紹介。
private struct BriefingCard: View {
    let jutsu: Jutsu
    let cameraNotice: CameraController.UnavailableReason?
    /// もう覚えてある印の数。前に練習した続きから始められることを伝える。
    let taughtCount: Int
    let onBegin: () -> Void
    let onTeachAgain: () -> Void
    let onWeaveByHand: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text(jutsu.displayName)
                .font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(jutsu.derivation)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            VStack(spacing: 10) {
                ForEach(Array(jutsu.steps.enumerated()), id: \.element.id) { index, step in
                    HStack(spacing: 12) {
                        Text(index + 1, format: .number)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.cyan)
                            .frame(width: 20, alignment: .trailing)
                        // 一覧は結んだ形だけでよい。3 つ並べて動かすと目移りする。
                        SealStill(seal: step.seal, size: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(step.seal.displayName)
                                    .font(.headline)
                                Text(step.seal.reading)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            Text(step.phase)
                                .font(.caption)
                                .textCase(.uppercase)
                                .foregroundStyle(.cyan)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    // 図は読み上げに乗らないので、手の形を言葉でも渡す。
                    // 一覧の行には形の指示が出ていないため、ここだけは補う。
                    .accessibilityValue(step.instruction)
                }
            }
            .frame(maxWidth: 320)

            if let cameraNotice {
                CameraUnavailableNotice(reason: cameraNotice)
                Button(String(localized: "Weave on screen"), action: onWeaveByHand)
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
            } else if taughtCount >= jutsu.steps.count {
                resumeNotice(String(localized: "Every seal is already taught."))
                beginButton
                teachAgainButton
            } else if taughtCount > 0 {
                // 途中で閉じた人を最初に戻さない。覚えた分は残っていると先に言う。
                resumeNotice(String(localized: "You have already taught \(taughtCount) of \(jutsu.steps.count) seals."))
                Button(String(localized: "Continue"), action: onBegin)
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                teachAgainButton
            } else {
                beginButton
            }
        }
        .padding(28)
        .background(.black.opacity(0.55), in: .rect(cornerRadius: 24))
    }
}

/// 1 つの印を覚え終えたことを見せ、次へ進む合図を待つカード。
///
/// 覚えた瞬間に次の印へ移ると、手を解く間も気づく間もないまま画面だけが進む。
/// 色だけで「覚えた」と言わないよう、記号・文字・次の一手を並べる。
private struct SealLearnedCard: View {
    let step: Jutsu.Step
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.cyan)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(String(localized: "Learned"))
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(step.seal.displayName)
                        .font(.title2.weight(.semibold))
                    Text(step.seal.reading)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)

            Text(String(localized: "Rest your hands. Continue when you are ready."))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(String(localized: "Continue"), action: onContinue)
                .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}

private extension BriefingCard {
    var beginButton: some View {
        Button(String(localized: "Begin"), action: onBegin)
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
    }

    /// 覚えてある印が本編で当たらないときの、唯一の抜け道。
    var teachAgainButton: some View {
        Button(String(localized: "Teach them again"), action: onTeachAgain)
            .font(.footnote)
            .tint(.white)
    }

    /// 前の練習が残っていることの知らせ。色だけでなく記号と文字で示す。
    func resumeNotice(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
        }
        .font(.callout)
        .foregroundStyle(.white.opacity(0.85))
        .multilineTextAlignment(.center)
    }
}

/// お手本登録が行き詰まったときの案内。
///
/// ここで止めないことが肝心。理由ごとに次の一手を出し、
/// どの理由でも「画面で結ぶ」へ逃げられるようにする。
private struct TeachingStalledCard: View {
    let failure: WeaveRun.TeachingFailure
    let onRetry: () -> Void
    let onWeaveByHand: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbolName)
                .font(.system(size: 44))
                .foregroundStyle(.white.opacity(0.8))

            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            // 近すぎた 2 つがどれなのかを、文章に埋めずに並べて見せる。
            if case .tooAlike(let first, let second) = failure {
                HStack(spacing: 10) {
                    Text(first.displayName)
                    Image(systemName: "arrow.left.and.right")
                        .font(.footnote)
                    Text(second.displayName)
                }
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.white.opacity(0.16), in: .capsule)
                .accessibilityElement(children: .combine)
            }

            HStack(spacing: 12) {
                Button(String(localized: "Try again"), action: onRetry)
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                Button(String(localized: "Weave on screen"), action: onWeaveByHand)
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .padding(28)
        .background(.black.opacity(0.55), in: .rect(cornerRadius: 24))
    }

    private var symbolName: String {
        switch failure {
        case .noHands: "eye.slash"
        case .unsteady: "hand.wave"
        case .tooAlike: "equal.circle"
        }
    }

    private var message: String {
        switch failure {
        case .noHands:
            String(localized: "I cannot see your hands yet. Try more light, or hold them further from the camera — or weave the seals on screen instead.")
        case .unsteady:
            String(localized: "I could not get a steady look at that seal. Hold it still for a moment longer and I will try again.")
        case .tooAlike:
            String(localized: "These two seals look too alike for me to tell apart. Teach them again, making each shape more distinct.")
        }
    }
}

/// 術が成立したあとのカード。
private struct CompletionCard: View {
    let jutsu: Jutsu
    let onAgain: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            // 成立したことは色だけでなく、記号と文字でも示す。
            Image(systemName: "drop.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.cyan)

            Text(jutsu.displayName)
                .font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(String(localized: "The veil rises."))
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))

            Button(String(localized: "Weave again"), action: onAgain)
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .padding(.top, 4)
        }
        .padding(28)
        .background(.black.opacity(0.5), in: .rect(cornerRadius: 24))
    }
}

/// カメラが使えない理由の表示。
private struct CameraUnavailableNotice: View {
    let reason: CameraController.UnavailableReason

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: reason.symbolName)
                Text(reason.title)
                    .font(.headline)
            }
            Text(reason.message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// 開発用の操作盤をしまっておく場所。**開発ビルドにだけ入る。**
///
/// 本編の HUD とぶつかるので、ふだんは畳んでおく。
/// 十二支 12 種の計測手順（`NOTES/phase2-measurement.md`）がまだここに依存している。
private struct DeveloperTools: View {
    let camera: CameraController
    @State private var isExpanded = false
    /// 捨てたことをその場で言う。押しても画面が紹介へ戻るだけで、
    /// 効いたのかどうかが見分けにくいため。
    @State private var didResetTemplates = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button {
                isExpanded.toggle()
            } label: {
                Image(systemName: isExpanded ? "wrench.fill" : "wrench")
                    .font(.footnote)
                    .padding(8)
                    .background(.black.opacity(0.55), in: .circle)
            }
            .tint(.white)
            .accessibilityLabel("Developer tools")

            // 判定がずれたときに、紹介へ戻らずその場から撮り直す。
            // 覚えた印と保存した集計を捨てるので、破壊的な見た目にしてある。
            // スパナを開かなくても押せるよう、すぐ下に置いてある。
            Button(role: .destructive) {
                camera.teachEverySealAgainFromAnyStage()
                didResetTemplates = true
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.footnote)
                    .padding(8)
                    .background(.black.opacity(0.55), in: .circle)
            }
            .accessibilityLabel("Reset templates and teach again")
            .disabled(camera.isRecording)

            if isExpanded {
                RecordingPanel(camera: camera)
            }
        }
        .padding(12)
        .alert("Seals reset", isPresented: $didResetTemplates) {
            Button("OK") {}
        } message: {
            Text(String(localized: "Every taught seal is gone. Weave the first seal to teach them again."))
        }
    }
}

/// 十二支 12 種を実機で撮るための操作盤。
///
/// Phase 2 の計測はここから記録して、書き出した JSON を
/// `SeparabilityAnalyzer` にかけて採用する印を決める。
///
/// お手本の撮り直しはスパナの下に出してある。消える対象（`templates:` の数）は
/// ここの status 行に出るので、効いたかどうかはこの盤を開いて確かめる。
private struct RecordingPanel: View {
    let camera: CameraController
    @State private var label: Seal = .rat
    @State private var note: String = ""

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Seal", selection: $label) {
                    ForEach(Seal.allCases) { seal in
                        Text("\(seal.displayName) (\(seal.reading))").tag(seal)
                    }
                }
                .pickerStyle(.menu)
                .disabled(camera.isRecording)

                Button(camera.isRecording ? "Stop" : "Record") {
                    if camera.isRecording {
                        camera.stopRecording()
                    } else {
                        camera.startRecording(label: label, note: note)
                    }
                }
                .buttonStyle(.borderedProminent)
            }

            TextField("Lighting and angle", text: $note)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .disabled(camera.isRecording)

            Text(status)
                .font(.caption.monospacedDigit())

            if !camera.savedRecordings.isEmpty {
                ShareLink(items: camera.savedRecordings) {
                    Text("Export \(camera.savedRecordings.count) recording(s)")
                }
                .font(.caption)
            }
        }
        .padding(14)
        .background(.black.opacity(0.65), in: .rect(cornerRadius: 14))
        .foregroundStyle(.white)
    }

    private var status: String {
        let rate = String(format: "%.0f", camera.measuredDetectionRate)
        if let recording = camera.recordingLabel {
            return "REC \(recording.displayName) · \(camera.recordedFrameCount) frames · \(rate)/s"
        }
        if camera.lastRecordingWasEmpty {
            return "nothing recorded — check the camera is seeing your hands"
        }
        let seals = camera.recognizableSeals.count
        // hands と usable を並べて出す。密着した印で usable だけが 0 なら、
        // Vision は手を返していて特徴量の側で落としている、と切り分けられる。
        return "templates: \(seals) · hands: \(camera.detectedHandCount)"
            + " / joints: \(camera.returnedJointCount) / usable: \(camera.usableHandCount)"
            + " · \(rate)/s · vision failures: \(camera.visionFailureCount)"
    }
}
#endif
