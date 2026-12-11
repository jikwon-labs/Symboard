import Foundation

/// 콘솔에 나온 그림 파일 경로를 Cmd+클릭하면 그 콘솔과 선으로 이은 이미지 타일로 연다.
/// claude 가 캡처한 화면을 `/private/tmp/.../shot.png` 처럼 경로로만 알려 줘서, 보드 안에서 바로 보려고 만들었다.
/// 그림이 아닌 파일·폴더 경로는 Finder 에서 골라 보여 준다(`filePath`).
public enum ConsoleImageLinks {
    /// 콘솔 → 이미지 타일 선(NodeLink.style).
    public static let linkStyle = "image"

    public static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp"]

    /// 콘솔 한 줄에서 index 번째 글자를 Cmd+클릭했을 때 열 그림 파일 경로. 그림 경로가 아니면 nil.
    /// - 공백 없는 덩어리 하나를 경로로 본다(공백이 든 경로는 알아보지 못한다).
    /// - 백틱·따옴표·괄호·끝 문장 부호, `file://`, 마크다운 링크의 `[글](`, 줄 끝 `:12` 같은 줄 번호는 뗀다.
    /// - `/` 나 `~/` 로 시작하는 절대 경로만. `~` 는 home 으로 바꾼다. 파일이 실제로 있는지는 부르는 쪽이 본다.
    public static func path(at index: Int, in line: String, home: String = NSHomeDirectory()) -> String? {
        word(at: index, in: line).flatMap { imagePath($0, home: home) }
    }

    /// 콘솔 한 줄에서 index 번째 글자를 Cmd+클릭했을 때의 파일·폴더 경로(종류 상관없이). 경로가 아니면 nil.
    /// 다듬는 규칙은 `path(at:in:home:)` 과 같다. 파일이 실제로 있는지는 부르는 쪽이 본다.
    public static func filePath(at index: Int, in line: String, home: String = NSHomeDirectory()) -> String? {
        word(at: index, in: line).flatMap { cleanPath($0, home: home) }
    }

    /// index 번째 글자를 품은 공백 없는 덩어리. 범위 밖이거나 공백이면 nil.
    static func word(at index: Int, in line: String) -> String? {
        let chars = Array(line)
        guard index >= 0, index < chars.count, !chars[index].isWhitespace else { return nil }
        var lo = index, hi = index
        while lo > 0, !chars[lo - 1].isWhitespace { lo -= 1 }
        while hi + 1 < chars.count, !chars[hi + 1].isWhitespace { hi += 1 }
        return String(chars[lo...hi])
    }

    /// 덩어리 하나를 그림 파일 경로로 다듬는다. 아니면 nil.
    static func imagePath(_ token: String, home: String) -> String? {
        guard let path = cleanPath(token, home: home) else { return nil }
        return extensions.contains((path as NSString).pathExtension.lowercased()) ? path : nil
    }

    /// 덩어리 하나를 절대 경로로 다듬는다. 아니면 nil.
    static func cleanPath(_ token: String, home: String) -> String? {
        var s = Substring(token)
        if let r = s.range(of: "](") { s = s[r.upperBound...] }
        let wrappers: Set<Character> = ["`", "'", "\"", "(", ")", "[", "]", "<", ">", "*", ",", ";", ".", "!", "?", "“", "”", "‘", "’"]
        while let f = s.first, wrappers.contains(f) { s = s.dropFirst() }
        while let l = s.last, wrappers.contains(l) { s = s.dropLast() }
        if s.hasPrefix("file://") { s = s.dropFirst("file://".count) }
        var path = String(s)
        // 줄 번호(`shot.png:12`, `shot.png:12:3`)는 뗀다.
        if let r = path.range(of: #"(:\d+)+$"#, options: .regularExpression) { path.removeSubrange(r) }
        if path.hasPrefix("~/") { path = home + path.dropFirst() }
        guard path.hasPrefix("/"), path.count > 1 else { return nil }
        if path.contains("%"), let decoded = path.removingPercentEncoding { path = decoded }
        return path
    }
}
