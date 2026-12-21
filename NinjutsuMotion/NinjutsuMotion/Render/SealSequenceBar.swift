import SwiftUI

/// 術に必要な印の並びと、どこまで結べたか。
///
/// 状態は**記号・文字・位置**の 3 つで示す。色相だけに頼らない
/// （色覚の違いで「どれが済んだのか」が読めなくなる状態を作らない）。
struct SealSequenceBar: View {
    /// いまどの段階の並びを見せているか。「済み」の語がこれで変わる。
    enum Phase {
        /// お手本を登録している。
        case learning
        /// 印を結んでいる。
        case weaving
    }

    let steps: [Jutsu.Step]
    /// 済んだ手の数。
    let completedCount: Int
    let phase: Phase

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                chip(for: step, state: state(at: index))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.black.opacity(0.55), in: .capsule)
    }

    private enum ChipState {
        case done, current, upcoming

        var symbolName: String {
            switch self {
            case .done: "checkmark.circle.fill"
            case .current: "circle.dotted"
            case .upcoming: "circle"
            }
        }
    }

    private func state(at index: Int) -> ChipState {
        if index < completedCount { return .done }
        if index == completedCount { return .current }
        return .upcoming
    }

    /// 状態を表す語。記号だけでは読み上げに乗らないので必ず添える。
    private func word(for state: ChipState) -> String {
        switch state {
        case .done:
            switch phase {
            case .learning: String(localized: "learned")
            case .weaving: String(localized: "woven")
            }
        case .current: String(localized: "now")
        case .upcoming: String(localized: "next")
        }
    }

    private func chip(for step: Jutsu.Step, state: ChipState) -> some View {
        HStack(spacing: 6) {
            Image(systemName: state.symbolName)
                .font(.footnote)
            Text(step.seal.displayName)
                .font(.subheadline.weight(state == .current ? .semibold : .regular))
        }
        .foregroundStyle(state == .upcoming ? .white.opacity(0.45) : .white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(state == .current ? .white.opacity(0.16) : .clear, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(step.seal.displayName)
        .accessibilityValue(word(for: state))
    }
}
