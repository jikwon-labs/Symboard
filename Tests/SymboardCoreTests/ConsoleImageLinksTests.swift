import Foundation
import Testing
@testable import SymboardCore

@Suite struct ConsoleImageLinksTests {
    let home = "/Users/me"

    func path(_ line: String, at needle: String) -> String? {
        let idx = line.distance(from: line.startIndex, to: line.range(of: needle)!.lowerBound)
        return ConsoleImageLinks.path(at: idx, in: line, home: home)
    }

    @Test func findsImagePathUnderClick() {
        let p = "/private/tmp/claude-501/s/99/scratchpad/cart-always-sale.png"
        #expect(path("  - 캡처: \(p)", at: "cart-always") == p)
        #expect(path("  - 캡처: \(p)", at: "/private") == p)
        // 백틱·괄호·끝 문장 부호·마크다운 링크·file:// 는 뗀다.
        #expect(path("저장: `\(p)`.", at: "scratchpad") == p)
        #expect(path("(\(p))", at: "claude-501") == p)
        #expect(path("[캡처](\(p))", at: "tmp") == p)
        #expect(path("file://\(p)", at: "tmp") == p)
        #expect(path("\(p):12", at: "tmp") == p)
        #expect(path("\"/a/b c.png\"", at: "c.png") == nil)
    }

    @Test func expandsHomeAndChecksExtension() {
        #expect(path("see ~/Desktop/Shot.JPG now", at: "Desktop") == "/Users/me/Desktop/Shot.JPG")
        #expect(path("see /a/b/notes.txt", at: "notes") == nil)
        #expect(path("see relative/shot.png", at: "shot") == nil)
        #expect(path("see /a/b/%ED%95%9C.png", at: "%ED") == "/a/b/한.png")
        // 공백이나 줄 밖을 누르면 없음.
        #expect(ConsoleImageLinks.path(at: 3, in: "see /a.png", home: home) == nil)
        #expect(ConsoleImageLinks.path(at: 99, in: "/a.png", home: home) == nil)
    }

    @Test func filePathTakesAnyAbsolutePath() {
        func file(_ line: String, at needle: String) -> String? {
            let idx = line.distance(from: line.startIndex, to: line.range(of: needle)!.lowerBound)
            return ConsoleImageLinks.filePath(at: idx, in: line, home: home)
        }
        // 그림이 아닌 파일·폴더도, 다듬는 규칙은 그림 경로와 같다.
        #expect(file("근거는 `/a/b/content-view.tsx:48` 에서", at: "content") == "/a/b/content-view.tsx")
        #expect(file("폴더 ~/Documents/side/ 확인", at: "side") == "/Users/me/Documents/side/")
        #expect(file("/private/tmp/shot.png", at: "shot") == "/private/tmp/shot.png")
        // 상대 경로·주소는 아니다.
        #expect(file("see src/app.ts", at: "app") == nil)
        #expect(file("open localhost:3100/content", at: "content") == nil)
        #expect(file("https://x.com/a", at: "x.com") == nil)
    }
}
