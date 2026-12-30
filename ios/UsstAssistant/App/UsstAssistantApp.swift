import SwiftUI

@main struct UsstAssistantApp: App {
    @StateObject private var model = UsstAssistantApp.makeModel()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(model).task { await model.start() } }
    }

    @MainActor private static func makeModel() -> AppModel {
        #if DEBUG
        // 在 Scheme 的启动参数里加 -demo，用示例数据看界面，不连任何服务。
        if ProcessInfo.processInfo.arguments.contains("-demo") { return .demo() }
        #endif
        return AppModel()
    }
}
