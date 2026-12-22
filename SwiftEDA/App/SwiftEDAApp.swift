import SwiftUI

/// SwiftEDA MVP —— 纯 Swift（SwiftUI + CoreGraphics + PencilKit）的 iPad 原生 PCB 查看与草图编辑器。
@main
struct SwiftEDAApp: App {
    @StateObject private var store = ProjectStore()

    var body: some Scene {
        WindowGroup {
            ProjectsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}