import Foundation

/// 엔진 전용 스레드 하나.
///
/// **왜 DispatchQueue 가 아닌가.** 상류 네이티브 호스트는 세션 표를
/// `thread_local! { static HOST ... }` 에 들고 있고(bindings/Native/src/session.rs:175),
/// `capabilities` 가 스스로 `"threadAffine":true` 라고 알린다. 핸들을 만든 스레드가 아닌 곳에서
/// 쓰면 `invalidArgument` + "unknown, closed, or wrong-thread handle" 로 거부된다.
///
/// **직렬 DispatchQueue 로는 안 된다.** 직렬 큐는 순서만 보장하고 **같은 스레드를 보장하지 않는다.**
/// 작업 항목마다 스레드 풀의 다른 스레드에서 돌 수 있다. 그러면 렌더가 어쩌다 한 번씩
/// 실패하고, 시험에서는 통과하고 기기에서만 깨지는 가장 비싼 종류의 버그가 된다.
///
/// 그래서 `Thread` 를 하나 띄워 두고 모든 FFI 호출을 그 스레드로 보낸다.
/// 앱 전체에서 **하나만** 쓴다 — 문서를 여러 개 열어도 세션 핸들만 여러 개이고 스레드는 하나다.
/// 앱이 사는 동안 내려가지 않는다(내릴 이유가 없고, 내리면 세션이 전부 무효가 된다).
final class RhwpEngineThread {
    static let shared = RhwpEngineThread()

    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var pending: [() -> Void] = []
    private var engineThread: Thread?

    private init() {
        // 모든 저장 속성에 기본값이 있으므로 이 시점에 self 는 완전히 초기화돼 있다.
        let ready = DispatchSemaphore(value: 0)
        let worker = Thread { [self] in
            lock.lock()
            engineThread = Thread.current
            lock.unlock()
            ready.signal()
            runLoop()
        }
        worker.name = "com.sojubada.hwp4tvos.engine"
        worker.qualityOfService = .userInitiated
        // 조판·렌더에 깊은 재귀가 있을 수 있다. 기본 512KB 로는 모자랄 수 있어 넉넉히 둔다.
        worker.stackSize = 4 * 1024 * 1024
        worker.start()
        ready.wait()
        DiagLog.info(.lifecycle, "engine thread start",
                     detail: "stack=\(worker.stackSize) qos=userInitiated")
    }

    private func runLoop() {
        while true {
            semaphore.wait()
            // 직접 띄운 스레드는 자동 해제 풀을 비워 주는 곳이 없다. 일 하나마다 비우지 않으면 쪽 비트맵(약 14MB)이
            // 문서를 닫은 뒤에도 쌓인다(문서 150번 여닫으면 600MB — 2026-12-23 시뮬레이터 시험).
            autoreleasepool {
                lock.lock()
                let work = pending.isEmpty ? nil : pending.removeFirst()
                lock.unlock()
                work?()
            }
        }
    }

    /// 지금 이 스레드가 엔진 스레드인가. 재진입 교착을 막는 데 쓴다.
    var isCurrent: Bool {
        lock.lock()
        defer { lock.unlock() }
        return Thread.current === engineThread
    }

    /// 엔진 스레드에서 `body` 를 돌리고 결과를 기다린다.
    ///
    /// 이미 엔진 스레드 안이면 그대로 부른다 — 그러지 않으면 자기 자신을 기다려 멈춘다.
    func sync<T>(_ body: () throws -> T) throws -> T {
        if isCurrent { return try body() }

        var result: Result<T, Error>?
        let done = DispatchSemaphore(value: 0)

        // body 는 done.wait() 로 끝을 반드시 기다리므로 실제로 탈출하지 않는다.
        withoutActuallyEscaping(body) { escapable in
            lock.lock()
            pending.append {
                result = Result { try escapable() }
                done.signal()
            }
            lock.unlock()
            semaphore.signal()
            done.wait()
        }

        guard let result else { throw RhwpError.engineThreadGone }
        return try result.get()
    }

    /// 엔진 스레드에서 돌리고 **결과를 메인에서** 받는다. 호출하는 쪽을 막지 않는다.
    ///
    /// 화면 쪽(파이프라인·캐럿 제어기·하네스)은 이것만 쓴다. `sync` 를 메인에서 부르면
    /// 조판이 길어질 때 화면이 멈춘다.
    func perform<T>(_ body: @escaping () throws -> T,
                    completion: @escaping (Result<T, Error>) -> Void) {
        async {
            let outcome = Result { try body() }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// 기다리지 않고 보낸다. 닫기·버퍼 해제처럼 결과를 보지 않는 일에만 쓴다.
    func async(_ body: @escaping () -> Void) {
        lock.lock()
        pending.append(body)
        lock.unlock()
        semaphore.signal()
    }
}
