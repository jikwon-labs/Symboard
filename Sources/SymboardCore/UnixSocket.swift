import Foundation

/// 같은 맥 안 유닉스 소켓(앱 ↔ agentd, 앱 ↔ MCP 도구)의 주소 묶기.
public enum UnixSocket {
    /// 경로가 sockaddr_un 에 들어가는 길이인지.
    public static func fits(_ path: String) -> Bool {
        path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    }

    /// 듣는 쪽. 경로가 너무 길거나 실패하면 false.
    public static func bind(_ fd: Int32, _ path: String) -> Bool { with(path) { Darwin.bind(fd, $0, $1) } }

    /// 거는 쪽. 경로가 너무 길거나 실패하면 false.
    public static func connect(_ fd: Int32, _ path: String) -> Bool { with(path) { Darwin.connect(fd, $0, $1) } }

    private static func with(_ path: String, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
        guard fits(path) else { return false }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { p in
            p.copyBytes(from: bytes)
            p[bytes.count] = 0
        }
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }
}
