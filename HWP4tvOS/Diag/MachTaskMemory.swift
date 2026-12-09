import Darwin

/// 프로세스 실제 메모리 사용량.
///
/// 애플TV 는 footprint **2,097MB** 에서 앱을 종료한다(Argo 실측). 엔진 쪽 캐시 상한을
/// 쓸 수 없으므로(설계 11.2절) 우리가 이 값을 보고 캐시를 비운다.
/// 파일 페이지는 `phys_footprint` 에 잡히지 않으므로 `mmap` 한 문서는 세지 않는다 —
/// 그래서 큰 문서를 파일로 두는 설계가 성립한다.
public enum MachTaskMemory {
    public static func currentFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return info.phys_footprint
    }

    public static func currentFootprintMB() -> Double {
        Double(currentFootprintBytes()) / (1024 * 1024)
    }
}
