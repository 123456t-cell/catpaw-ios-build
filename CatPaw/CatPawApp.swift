import SwiftUI
import UIKit

/// 方向锁：全屏时锁横屏，退出后锁竖屏。
/// 放在 AppDelegate 里返回 mask 才真正稳定 —— 只用 requestGeometryUpdate，
/// App 一旦进后台系统就把锁收回，回来会按设备姿态转回竖屏。
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.mask
    }
}

@main
struct CatPawApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}
