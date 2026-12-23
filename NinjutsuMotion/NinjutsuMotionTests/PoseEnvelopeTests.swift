import Foundation
import Testing
@testable import NinjutsuMotion

@Suite("PoseEnvelope")
struct PoseEnvelopeTests {

    private func points(_ pairs: [(Double, Double)], confidence: Double = 1) -> [JointPoint] {
        pairs.map { JointPoint(x: $0.0, y: $0.1, confidence: confidence) }
    }

    /// 形の材料。左右非対称にしてあるのは、回転させたときに
    /// たまたま一致するのを避けるため。
    private let shape: [(Double, Double)] = [(0, 0), (1, 0), (1, 0.4), (0.3, 0.8), (0, 0.5)]

    @Test("凸包は内側の点を落とし、外周だけを残す")
    func hullKeepsOnlyTheOutline() {
        let inside = CGPoint(x: 0.5, y: 0.5)
        let hull = PoseEnvelope.convexHull(of: [
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
            CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1),
            inside
        ])

        #expect(hull.count == 4)
        #expect(hull.contains(inside) == false)
        #expect(abs(PoseEnvelope.area(of: hull) - 1) < 1e-9)
        #expect(abs(PoseEnvelope.perimeter(of: hull) - 4) < 1e-9)
    }

    @Test("一直線に並んだ点は、中間を残さない")
    func hullDropsCollinearPoints() {
        let hull = PoseEnvelope.convexHull(of: [
            CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0)
        ])
        #expect(hull.count == 2)
    }

    @Test("点が 3 つに満たない、または大きさが取れないフレームでは形を測らない")
    func refusesTooFewPoints() {
        #expect(PoseEnvelope(points: points([(0, 0), (1, 1)]), scale: 0.2) == nil)
        #expect(PoseEnvelope(points: points([(0, 0), (1, 1), (0, 1)]), scale: 0) == nil)
    }

    @Test("手が大きくても小さくても値は変わらない")
    func isScaleInvariant() throws {
        let small = try #require(PoseEnvelope(points: points(shape), scale: 1))
        let large = try #require(
            PoseEnvelope(points: points(shape.map { ($0.0 * 3, $0.1 * 3) }), scale: 3)
        )

        #expect(abs(small.elongation - large.elongation) < 1e-9)
        #expect(abs(small.compactness - large.compactness) < 1e-9)
        #expect(abs(small.fill - large.fill) < 1e-9)
        #expect(abs(small.span - large.span) < 1e-9)
        #expect(abs(small.spread - large.spread) < 1e-9)
    }

    @Test("回しても細長さと丸さは変わらない")
    func elongationAndCompactnessAreRotationInvariant() throws {
        let angle = 0.7
        let turned = shape.map {
            ($0.0 * cos(angle) - $0.1 * sin(angle), $0.0 * sin(angle) + $0.1 * cos(angle))
        }
        let upright = try #require(PoseEnvelope(points: points(shape), scale: 1))
        let rotated = try #require(PoseEnvelope(points: points(turned), scale: 1))

        #expect(abs(upright.elongation - rotated.elongation) < 1e-9)
        #expect(abs(upright.compactness - rotated.compactness) < 1e-9)
    }

    @Test("縦長と横長では主軸が 90 度違う")
    func axisTellsTallFromWide() throws {
        let tall = try #require(
            PoseEnvelope(points: points([(0, 0), (0.05, 0.5), (0, 1), (-0.05, 0.5)]), scale: 1)
        )
        let wide = try #require(
            PoseEnvelope(points: points([(0, 0), (0.5, 0.05), (1, 0), (0.5, -0.05)]), scale: 1)
        )

        // 主軸は 2θ で持つので、90 度の違いはベクトルの反転として出る。
        // θ のまま持つと、同じ向きの手がフレームごとに 180 度跳ねる。
        let tallX = try #require(tall.axisX)
        let wideX = try #require(wide.axisX)
        #expect(tallX < 0)
        #expect(wideX > 0)
        #expect(abs(tallX + wideX) < 1e-9)
    }

    @Test("等方に広がった点群では、主軸を決めない")
    func refusesAnAxisWithoutADirection() throws {
        // 向きが決まらないのに 0 を入れると、「そういう向き」として照合されてしまう。
        let isotropic = try #require(
            PoseEnvelope(points: points([(0, 1), (1, 0), (0, -1), (-1, 0)]), scale: 1)
        )
        #expect(isotropic.axisX == nil)
        #expect(isotropic.axisY == nil)
    }

    @Test("偏りの弱い点群でも、主軸を決めない")
    func refusesAnAxisWhenBarelyAnisotropic() throws {
        // わずかに縦長なだけの点群。向きは数値の綾で決まるので、名乗らせない。
        let barely = try #require(
            PoseEnvelope(points: points([(0, 1.01), (1, 0), (0, -1.01), (-1, 0)]), scale: 1)
        )
        #expect(barely.axisX == nil)
        #expect(barely.axisY == nil)
    }

    @Test("細長い形ほど elongation が大きい")
    func elongationGrowsWithStretch() throws {
        let square = try #require(
            PoseEnvelope(points: points([(0, 0), (1, 0), (1, 1), (0, 1)]), scale: 1)
        )
        let stretched = try #require(
            PoseEnvelope(points: points([(0, 0), (3, 0), (3, 0.2), (0, 0.2)]), scale: 1)
        )

        #expect(square.elongation < 0.001, "正方形は細長くない")
        #expect(stretched.elongation > square.elongation)
    }

    @Test("角張った形ほど compactness が下がる")
    func compactnessDropsOnAngularShapes() throws {
        let square = try #require(
            PoseEnvelope(points: points([(0, 0), (1, 0), (1, 1), (0, 1)]), scale: 1)
        )
        let triangle = try #require(
            PoseEnvelope(points: points([(0, 0), (1, 0), (0.5, 0.87)]), scale: 1)
        )

        #expect(triangle.compactness < square.compactness)
    }

    @Test("広がった構えほど span と fill が大きい")
    func spanAndFillGrowWithReach() throws {
        let tight = try #require(
            PoseEnvelope(points: points([(0, 0), (0.3, 0), (0.3, 0.3), (0, 0.3)]), scale: 1)
        )
        let open = try #require(
            PoseEnvelope(points: points([(0, 0), (1.2, 0), (1.2, 1.2), (0, 1.2)]), scale: 1)
        )

        #expect(open.span > tight.span)
        #expect(open.fill > tight.fill)
        #expect(open.spread > tight.spread)
    }
}
