import Testing
@testable import NinjutsuMotion

/// テストターゲットが生きていて、アプリのモジュールを @testable import できることの確認。
/// 中身のあるテストは Phase 2（分類器）と Phase 3（状態機械）で追加する。
@Suite("Smoke")
struct SmokeTests {
    @Test("Test target is wired up")
    func testTargetIsWiredUp() {
        #expect(Bool(true))
    }
}
