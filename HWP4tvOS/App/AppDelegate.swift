import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // 순서가 중요하다: 파일 Sink 를 먼저 열어야 그 뒤 로그가 파일에 남는다.
        DiagFileSink.shared.start()
        DiagWebDAVSink.shared.start()
        DiagLog.info(.lifecycle, "app launch", detail: "stage=1")

        KeyRouter.shared.start()
        GCMouseProbe.shared.start()
        X1MouseController.shared.start()

        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = UINavigationController(rootViewController: RootViewController())
        w.makeKeyAndVisible()
        window = w
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        DiagLog.info(.lifecycle, "app background",
                     detail: "footprintMB=\(DiagScreenViewController.footprintMB())")
    }

    func applicationWillTerminate(_ application: UIApplication) {
        DiagLog.info(.lifecycle, "app terminate",
                     detail: "footprintMB=\(DiagScreenViewController.footprintMB())")
    }
}
