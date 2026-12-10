import UIKit

// 키보드 누름을 UIKit 보다 먼저 거르려고 UIApplication 하위 클래스(AppApplication)를 쓴다.
// 그래서 @main 대신 이 파일이 진입점이다.
UIApplicationMain(
    CommandLine.argc,
    CommandLine.unsafeArgv,
    NSStringFromClass(AppApplication.self),
    NSStringFromClass(AppDelegate.self)
)
