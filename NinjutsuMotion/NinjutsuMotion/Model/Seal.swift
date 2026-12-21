import Foundation

/// 十二支の印。
///
/// これは実在の体系で、密教の印相に由来する。特定の作品の創作ではない。
/// 表示名は規約により英語（`displayName`）、読みは文化的な手がかりとして併記する。
///
/// どの印をカメラ判定に使うかは Phase 2 の実測で決める。ここでは 12 種すべてを
/// 定義しておき、判定対象かどうかは別に持つ。
nonisolated enum Seal: String, CaseIterable, Codable, Sendable, Identifiable {
    case rat, ox, tiger, hare, dragon, snake
    case horse, ram, monkey, bird, dog, boar

    var id: String { rawValue }

    /// 画面表示用の英語名。
    var displayName: String {
        switch self {
        case .rat: "Rat"
        case .ox: "Ox"
        case .tiger: "Tiger"
        case .hare: "Hare"
        case .dragon: "Dragon"
        case .snake: "Snake"
        case .horse: "Horse"
        case .ram: "Ram"
        case .monkey: "Monkey"
        case .bird: "Bird"
        case .dog: "Dog"
        case .boar: "Boar"
        }
    }

    /// 日本語の読み（ローマ字）。文化的な学びのために表示する。
    var reading: String {
        switch self {
        case .rat: "Ne"
        case .ox: "Ushi"
        case .tiger: "Tora"
        case .hare: "U"
        case .dragon: "Tatsu"
        case .snake: "Mi"
        case .horse: "Uma"
        case .ram: "Hitsuji"
        case .monkey: "Saru"
        case .bird: "Tori"
        case .dog: "Inu"
        case .boar: "I"
        }
    }
}
