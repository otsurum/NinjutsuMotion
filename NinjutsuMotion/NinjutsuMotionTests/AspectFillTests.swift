import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("AspectFill")
struct AspectFillTests {

    private let view = CGSize(width: 400, height: 800)

    @Test("中心は切り落としに関わらず中心のまま")
    func centerStaysCentered() {
        for aspect in [16.0 / 9.0, 9.0 / 16.0, 1.0] {
            let point = AspectFill.point(
                normalized: CGPoint(x: 0.5, y: 0.5),
                sourceAspect: aspect,
                in: view
            )
            #expect(abs(point.x - 200) < 0.0001, "aspect \(aspect) で横の中心がずれた")
            #expect(abs(point.y - 400) < 0.0001, "aspect \(aspect) で縦の中心がずれた")
        }
    }

    @Test("映像が横長なら左右がはみ出し、端は画面の外に出る")
    func widerSourceOverflowsHorizontally() {
        // 縦長の画面に 16:9 の映像。高さを合わせるので幅が 800 * 16/9 ≒ 1422 になる。
        let left = AspectFill.point(normalized: CGPoint(x: 0, y: 0.5), sourceAspect: 16.0 / 9.0, in: view)
        let right = AspectFill.point(normalized: CGPoint(x: 1, y: 0.5), sourceAspect: 16.0 / 9.0, in: view)
        #expect(left.x < 0)
        #expect(right.x > view.width)
        // 上下は切り落とされない。
        #expect(abs(left.y - 400) < 0.0001)
    }

    @Test("映像が画面より縦長なら上下がはみ出す")
    func tallerSourceOverflowsVertically() {
        // 画面は 400x800（縦横比 0.5）。それより縦長の 0.25 を与えると、
        // 幅を合わせた結果の高さが 1600 になり、上下がはみ出す。
        let top = AspectFill.point(normalized: CGPoint(x: 0.5, y: 1), sourceAspect: 0.25, in: view)
        let bottom = AspectFill.point(normalized: CGPoint(x: 0.5, y: 0), sourceAspect: 0.25, in: view)
        #expect(top.y < 0)
        #expect(bottom.y > view.height)
        #expect(abs(top.x - 200) < 0.0001)
    }

    @Test("縦横比が画面と同じなら画面いっぱいに線形で写る")
    func matchingAspectMapsLinearly() {
        let point = AspectFill.point(normalized: CGPoint(x: 0.25, y: 0.75), sourceAspect: 0.5, in: view)
        #expect(abs(point.x - 100) < 0.0001)
        // Vision は左下原点なので y は反転する。
        #expect(abs(point.y - 200) < 0.0001)
    }

    @Test("覆ったあとの映像は画面より小さくならない")
    func displayedSizeAlwaysCovers() {
        for aspect in [0.2, 0.5, 1.0, 1.777, 4.0] {
            let size = AspectFill.displayedSize(sourceAspect: aspect, in: view)
            #expect(size.width >= view.width - 0.0001, "aspect \(aspect) で幅が足りない")
            #expect(size.height >= view.height - 0.0001, "aspect \(aspect) で高さが足りない")
        }
    }

    @Test("縦横比や表示領域が壊れていても落ちない")
    func handlesDegenerateInput() {
        #expect(AspectFill.displayedSize(sourceAspect: 0, in: view) == view)
        #expect(AspectFill.displayedSize(sourceAspect: -1, in: view) == view)
        let zero = CGSize.zero
        #expect(AspectFill.displayedSize(sourceAspect: 1.5, in: zero) == zero)
    }
}

@Suite("手の向きの折り返し")
struct PalmDirectionTests {

    /// 照合に渡す値が ±π をまたいでも連続していること。
    ///
    /// 生の角度を使っていた頃は、ほぼ同じ向きの手が「約 2π 離れている」と判定され、
    /// 横向きの印でちらついた。sin/cos に分けたことでそれが起きないのを固定する。
    @Test("±π をまたいでも照合用の値は連続している")
    func palmDirectionIsContinuousAcrossPi() throws {
        // 回転 π/2 のとき palmAngle はちょうど π。その両側で比べる。
        let justUnder = try #require(HandFeatures(SyntheticHand.make(rotation: .pi / 2 - 0.05)))
        let justOver = try #require(HandFeatures(SyntheticHand.make(rotation: .pi / 2 + 0.05)))

        // 生の角度は大きく離れて見える（この特徴をそのまま照合に使ってはいけない理由）。
        #expect(abs(justUnder.palmAngle - justOver.palmAngle) > 6)

        // 照合に渡す値は連続している。
        let a = SealFeatures(samples: [SyntheticHand.make(rotation: .pi / 2 - 0.05)]).flattened()
        let b = SealFeatures(samples: [SyntheticHand.make(rotation: .pi / 2 + 0.05)]).flattened()
        for axis in ["x", "y"] {
            let key = "right.palmDirection.\(axis)"
            let left = try #require(a[key])
            let right = try #require(b[key])
            #expect(abs(left - right) < 0.2, "\(key) が ±π をまたいで飛んだ: \(left) vs \(right)")
        }
        // 生の角度が照合に混ざっていないこと。
        #expect(a["right.palmAngle"] == nil)
    }
}
