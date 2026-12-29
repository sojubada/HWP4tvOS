import UIKit

/// 진입점은 main.swift — 키보드 누름을 맨 앞에서 거르는 AppApplication 을 쓰려고 @main 을 쓰지 않는다.
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // 순서가 중요하다: 파일 Sink 를 먼저 열어야 그 뒤 로그가 파일에 남는다.
        DiagFileSink.shared.start()
        DiagWebDAVSink.shared.start()
        DiagLog.info(.lifecycle, "app launch", detail: "stage=1")

        KeyRouter.shared.start()
        AppKeyboard.install()            // 키보드로 앱 전체 조작(방향키 포커스·Return 실행·Esc 뒤로)
        GCMouseProbe.shared.start()
        PointerController.shared.start() // X1 중계기 마우스 → 커서·클릭으로 앱 전체 조작

        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = UINavigationController(rootViewController: RootViewController())
        w.makeKeyAndVisible()
        window = w
        Autopilot.startIfAsked()         // 시뮬레이터 시험(인자가 없으면 아무 일도 하지 않는다)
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
