import SwiftUI

@main
struct SealWeaverApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                // 忍者の世界観に合わせて常に暗色。端末設定の明暗には追従しない。
                .preferredColorScheme(.dark)
        }
    }
}
