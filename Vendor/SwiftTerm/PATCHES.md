# SwiftTerm 사본

원본: https://github.com/migueldeicaza/SwiftTerm 1.11.2 (b1262db5), MIT(`LICENSE`).
`Sources/SwiftTerm` 만 옮기고 `Package.swift` 는 라이브러리 대상 하나로 줄였다.

## 고친 곳

1. `LocalProcess.childProcessRead` — 읽기 작업이 끝났을 때(`done == true`)만 다음 읽기를 건다.
   원래는 낮은 수위 1 바이트로 조각이 올 때마다(`done == false` 포함) 새 `io.read` 를 걸어서,
   끝나지 않은 `OS_dispatch_operation` 과 직렬 큐가 출력 양에 비례해 쌓였다.
   Symboard 5차 많이 띄우기 시험(셸 24개 × 3000줄 다섯 번)에서 14만 6천 개, 약 65MB 까지 늘었다.
2. `MacTerminalView.FontSet` — 굵게·기울임 글꼴을 만들 때 기본 글꼴의 대체 글꼴 목록(cascade list)을 다시 붙인다.
   `NSFontManager.convert` 가 글꼴 설명의 `cascadeList` 를 버려서, Symboard 7차 터미널 한글 글꼴 설정이
   굵은 글자(claude 화면의 굵은 한글 등)에서는 적용되지 않고 macOS 기본 대체 글꼴로 돌아갔다.
   대체 글꼴도 같은 굵기·기울임으로 바꾸고, 붙어 있던 글자 범위(characterSet) 제한은 그대로 둔다.
3. `AppleTerminalView.resetFont` — 글꼴을 바꿀 때 창 크기가 바뀔 때와 같은 `processSizeChange` 로 칸 수를 다시 구한다.
   원래는 스크롤 막대 폭을 빼지 않은 전체 폭으로 열 수를 구해(오른쪽 두 칸이 막대 밑으로 들어감) `resize(cols:rows:)` 를 불렀고,
   그 안의 `softReset()` 이 돌고 있는 TUI(claude·codex)의 모드(커서 키 모드, 스크롤 영역 등)를 지웠다.
   Symboard 7차에서 설정의 글꼴을 바꾸면 떠 있는 콘솔에 바로 적용하므로 이 길을 탄다.
4. 콘솔 안 스크롤(Symboard 8차 1번).
   - `MacTerminalView.scrollWheel`: 프로그램이 마우스 보고 모드를 켰으면(claude 2.1.303 은 대체 화면 + anyEvent) 휠을 버튼 4·5 마우스 보고로 넘긴다.
     원래는 모드와 상관없이 지난 줄을 움직이려 해서, 지난 줄이 없는 대체 화면의 claude 에서는 휠이 아무 일도 하지 않았다.
     마우스 보고가 없는 대체 화면이면 위·아래 화살표로 보낸다(xterm alternate scroll). 트랙패드(정밀 스크롤)는 화소 양을 줄 높이로 나눠 모은다.
   - `AppleTerminalView.scrollTo`: 맨 아래가 아니면 `Terminal.userScrolling` 을 켠다. 원래 이 값을 켜는 곳이 없어 출력이 올 때마다 화면이 맨 아래로 튀었다.
   - `MacTerminalView.ensureCaretIsVisible`: 입력을 보내면 커서가 화면 안에 있어도 맨 아래로 돌린다.
   - `isScrolledBack`·`scrollToBottom()` 을 공개로 더했다("맨 아래로" 단추용).
5. 입력기 조합 중 글자 표시(Symboard 8차 9번). `MacTerminalView` 의 `setMarkedText`·`unmarkText`·`hasMarkedText`·`markedRange` 가 비어 있어
   한글 조합 중 글자가 확정되기 전까지 보이지 않았다. 조합 중 글자를 저장하고 커서 자리에 밑줄 친 글(터미널 글꼴·배경)로 겹쳐 그린다.
   폭은 글자 칸 수(한글 2칸)로. 커서가 움직이면(`updateCursorPosition`) 따라가고, 커서 뷰가 다시 붙으면 그 위로 올린다
   (확정 글자가 프로그램 메아리로 늦게 찍혀 겹쳐 보이던 문제). `insertText` 는 조합 표시를 지운다.
   `commitMarkedText()` 를 공개로 더했다(Option·Cmd 이동 키 전에 조합 중 글자를 먼저 확정해 보낸다).
6. 두 칸 글자 틈(Symboard 8차 8번). `AppleTerminalView` 글리프 그리기는 모든 글리프를 칸 왼쪽에 붙여 그린다.
   한글 글리프 폭은 12pt 에서 10.4pt 인데 두 칸은 14.8pt 라 글자마다 오른쪽에 4.4pt 틈이 생겨 "줍 니 다" 처럼 보였다.
   두 칸 글자 묶음(`columnWidth == 2`)은 `fitWideGlyphs`(MacTerminalView)로 글꼴을 두 칸의 84% 까지 키우되
   가장 높은 글리프 윗부분이 영문 글꼴 ascent 를 넘지 않게(최대 1.25배), 두 칸 가운데에 놓는다. 칸 위치는 그대로라 커서·선택·줄바꿈은 그대로다.
   이모지처럼 이미 넓은 글리프는 키우지 않고 가운데만 맞춘다.
7. 접두 글자가 붙은 CSI u(Symboard 8차 뒤 사용자 보고). `EscapeSequenceParser.dispatchCsi` 는 `CSI u` 를 접두 글자와 상관없이 커서 되돌리기(SCORC)로 처리했다.
   claude 2.1.314 는 시작할 때 kitty 키보드 프로토콜 질의 `ESC[?u` 를 보내는데, 이것이 앞서 `ESC 7` 로 저장한 위치(화면 위쪽)로 커서를 옮겨서
   폴더 신뢰 질문처럼 일반 화면에 상대 이동으로 다시 그리는 화면이 맨 위에 겹쳐 그려졌다(지난 화면 조각이 남음). 접두 글자(? > < =)가 있으면 아무것도 하지 않는다.
8. 화면에 없는 터미널의 그리기 건너뛰기(Symboard 성능 점검). 창에 붙지 않았거나(보고 있지 않은 작업공간의 캔버스)
   스스로나 조상이 숨겨졌으면(접힌 그룹) `AppleTerminalView.updateDisplay` 가 그리기 영역 계산·`setNeedsDisplay`·커서 옮기기·
   접근성 알림 두 개를 건너뛰고 `offscreenDirty` 만 켠다. 출력 해석(`Terminal.feed`)은 그대로 해서 버퍼는 늘 최신이다.
   다시 창에 붙거나 보이면(`viewDidMoveToWindow`·`viewDidUnhide`, MacTerminalView) 쌓인 갱신 범위를 비우고 전체를 다시 그린다.
   원래는 보이지 않는 콘솔도 출력이 오면 초당 최대 60번 갱신과 접근성 알림을 했다.
9. 일반 글자 Cmd+클릭(Symboard 15차). `MacTerminalView.mouseUp` 은 OSC 8 링크가 걸린 칸을 Cmd+클릭할 때만 `requestOpenLink` 를 불렀다.
   claude 화면의 주소는 대부분 OSC 8 없이 그냥 글자라 Cmd+클릭해도 아무 일이 없었다.
   OSC 8 링크가 아니면 공개 속성 `onCommandClickText` 에 클릭한 줄 글(자동 줄바꿈으로 이어진 앞뒤 줄 포함, 빈 칸은 공백)과
   그 안의 글자 위치, Shift 여부를 넘긴다. 주소를 찾는 일은 앱(`ConsoleWebLinks`)이 한다.
   `onCommandClickText` 가 붙어 있으면 Cmd+클릭의 누름·뗌(`mouseDown`·`mouseUp`)을 마우스 보고로 넘기지 않는다(`isAppCommandClick`).
   claude 는 마우스 보고를 켜고 있어서, 넘기면 claude 도 같은 링크를 기본 브라우저로 열어 두 곳에서 열렸다.
10. 줄 간격과 두 칸 글자 가로 넓히기(Symboard 콘솔 가독성).
   - `MacTerminalView.lineHeightScale`(공개, 기본 1)을 더했다. `computeFontDimensions` 가 칸 높이를 글꼴 높이(ascent+descent+leading)의 이 배수로 잡는다.
     원래는 글꼴 높이 그대로라 claude 화면의 한글 줄끼리 위아래가 거의 붙었다. 앱은 설정의 줄 간격(기본 1.2)을 넣는다.
   - 늘어난 높이는 `baselineOffset`(AppleTerminalView)이 위아래로 반씩 나눠 글자를 칸 가운데에 둔다. 글자 그리기와 `CaretView` 의 블록 커서 속 글자가 같은 값을 쓴다.
     원래 두 곳에 따로 있던 `ceil(descent+leading)` 계산을 이것으로 바꿨다. 줄 간격 1 이면 값이 같다.
   - `fitWideGlyphs`(패치 6): 높이 배율은 그대로(영문 ascent 를 넘지 않게, 최대 1.25배) 두고, 남은 틈은 글꼴 행렬로 가로만 최대 8% 넓혀
     두 칸의 90% 까지 채운다. 12pt SF Mono + Apple SD 산돌고딕 Neo 에서 한글 높이는 이미 영문 대문자보다 37% 커서 더 키우지 않았다.
     가운데 맞춤은 넓힌 글꼴의 실제 advance 로 한다.
11. 글자 그리기 비용 줄이기(Symboard 성능 점검 2차). `drawTerminalContents` 가 글리프 묶음(CTRun)마다
   `CTRunGetAttributes` 를 `[NSAttributedString.Key: Any]` 로 바꿨는데, 이 변환이 그리기 시간의 약 19% 였다.
   `NSDictionary` 그대로 두고 미리 만든 NSString 열쇠(`RunKey`)로 찾는다. 밑줄을 그리는 `drawRunAttributes` 는
   밑줄 속성이 있을 때만 Swift 사전으로 바꿔 부른다(그 함수는 밑줄만 그린다).
   글자색이 있는 묶음도 기본 글자색을 먼저 `set()` 했다가 덮어썼다(그리기 시간의 약 11%). 글자색이 없을 때만 기본색을 쓴다.
   패치 6·10 의 넓힌 글꼴 캐시 열쇠도 묶음마다 문자열을 만들지 않게 구조체(이름은 NSString 그대로)로 바꿨다.
12. 확대·축소 중 그리기 멈추기(Symboard 성능 점검 2차). 공개 속성 `drawingSuspended` 를 더했다. 켜져 있으면 패치 8 의
   `isOffscreen` 이 참이 되어 갱신을 건너뛰고, `draw` 도 바로 돌아간다. 끄면 쌓인 갱신을 비우고 전체를 한 번 다시 그린다.
   앱은 확대·축소하는 동안 이것을 켜고 터미널 위에 직전 화면 사진을 덮는다. 배율이 한 단계 바뀔 때마다 보이는 터미널을
   전부 새 배율로 다시 그리던 것이 확대·축소 때 메인 스레드의 약 3분의 1 이었다.
   보드에서 스크롤해 화면 밖으로 나간 터미널도 건너뛰게 해 봤지만, AppKit 이 이미 그리지 않아(재 보니 0%) 넣지 않았다.
13. 동기 출력이 끝날 때 바뀐 줄만, 커서는 떼지 않고 숨기기(Symboard 성능 점검 3차).
   - `Terminal.endSynchronizedOutput` 은 동기 출력(`CSI ? 2026 h/l`)이 끝날 때마다 화면 전체를 다시 그리게 했다.
     claude 는 장면마다 동기 출력으로 감싸 보내서, 스피너 한 칸이 돌 때도 모든 줄을 다시 그렸다.
     이제 그동안 화면에 보이던 사본과 지금 버퍼를 줄마다 견줘(`BufferLine.sameContent`) 달라진 줄만 갱신 범위에 더한다.
     크기·보는 위치(yDisp)·일반/대체 화면이 다르거나, 그림이 붙은 줄이면 예전처럼 전체를 그린다.
   - 커서 숨기기·보이기(`CSI ? 25 l/h`)마다 커서 뷰를 `removeFromSuperview`·`addSubview` 했다. 그때마다 AppKit 이
     창의 레이어 트리를 다시 만들었고, claude 는 장면마다 커서를 숨겼다 보인다. 커서 뷰는 붙여 둔 채 레이어의 `isHidden` 만 바꾼다
     (`setCaretShown`, 같은 값이면 건드리지 않음). 화면 밖 커서도 떼지 않고 숨긴다. iOS 쪽은 그대로다.
   - 커서 깜빡임은 초점이 있는 터미널만 한다(`CaretView.updateCursorStyle`). 보이는 콘솔마다 끝없는 깜빡임이 화면 합성을 일으켰다.
     창이 앞으로 오고 뒤로 가는 알림(`NSWindowDidBecomeMain`·`DidResignMain`)은 자기 창의 것만 본다. 원래는 아무 창이나 앞으로 오면
     모든 터미널의 깜빡임을 다시 켰다.
14. 동기 출력 동안 쌓인 커서 이동 범위 버리기, 테두리 자리 채움 묶기(Symboard 성능 점검 4차).
   - 커서가 옮겨지면 옛 줄과 새 줄이 갱신 범위에 들어간다. claude 는 장면마다 커서를 스피너 줄로 옮겼다가 입력창으로 돌려놓아,
     패치 13 뒤에도 스피너 줄부터 입력창 줄까지(4줄) 다시 그렸다. `beginSynchronizedOutput` 이 시작 때의 갱신 범위를 적어 두고,
     `markChangedRows` 는 그 범위로 되돌린 뒤 내용이 바뀐 줄만 더한다. 동기 출력 동안 `refresh`·`updateFullScreen`
     (색·화면 전환·크기·스크롤처럼 내용 비교로 알 수 없는 전체 다시 그리기 요청)이 있었으면 되돌리지 않고 예전처럼 둔다.
     같은 장면이 다시 오면 다시 그릴 줄이 없다.
   - `buildAttributedString` 은 테두리(U+2500~257F)·블록(U+2580~259F) 글자마다 자리 채움 공백을 NSAttributedString 하나로
     만들어 붙였다(속성 사전 변환 포함). 이것이 claude 입력창 테두리 줄 그리기의 절반이었다. 공백을 앞뒤 글과 같은 묶음에 이어 붙인다.
     속성이 같으므로 만들어지는 글은 같다.
15. 줄 그림 캐시(Symboard 성능 점검 4차). `drawTerminalContents` 는 줄마다 `buildAttributedString` 과
   `CTLineCreateWithAttributedString` 을 새로 했고, 화면 전체를 다시 그릴 때 이 둘이 그리기의 약 60% 였다.
   macOS 에서는 버퍼 줄 객체(ObjectIdentifier)마다 만든 글 조각과 CTLine 을 `lineRenderCache` 에 들고, 줄 내용(`sameContent`,
   만들 때 떠 둔 사본과 비교)과 선택 범위가 같으면 다시 쓴다. 출력이 흘러 화면이 밀려도 줄 객체는 그대로라 대부분 다시 쓴다.
   그림·kitty 자리 표시가 있는 줄은 넣지 않는다. 색·글꼴이 바뀌어 속성 캐시(`attributes`·`urlAttributes`)를 비울 때,
   `customBlockGlyphs`·선택 색을 바꿀 때, 창에서 떨어지거나 숨겨질 때 비운다. 화면 줄 수의 두 배+8 을 넘으면 이번 그리기에
   쓰지 않은 줄을 버린다. 콘솔 하나에 약 1.5MB 를 더 쓴다(출력이 흐르는 150칸×56줄 화면). iOS 쪽은 그대로다.
16. 그리기 색을 한 번만 구하고 테두리 직사각형을 묶어 칠하기(Symboard 성능 점검 5차).
   - RGB 로 만든 `NSColor`(`_NSTaggedPointerColor`)는 `cgColor` 를 부를 때마다 CGColor 를 새로 만든다. `drawTerminalContents` 는
     배경 묶음마다 `cgColor` 와 `setFill()`(속에서 또 CGColor)을, 글자 묶음마다 `cgColor` 를, 테두리 글자마다 `cgColor` 를 세 번 불렀다.
     콘솔 5개가 일하는 떠 있는 앱에서 이 색 구하기가 그리기 표본의 약 15% 였다.
     macOS 에서는 `memoCGColor` 가 NSColor 객체마다 한 번 구한 CGColor 를 들고 다시 쓴다(값에 NSColor 를 붙잡아 두어 주소가 재사용되지 않는다,
     1024 개를 넘으면 비운다). 화면 모양에 따라 바뀌는 시스템 색(`type != .componentBased`)은 담지 않고 예전처럼 구한다.
     배경은 `context.setFillColor` 한 번만 하고 `setFill()` 은 뺐다(같은 색을 두 번 정했다). 기본 글자색은 `set()` 대신 같은 CGColor 로 칠·선 색을 정한다.
   - 테두리 글자(`drawBoxDrawings`)는 칸마다 직사각형 두 개를 따로 `fill` 했다. claude 입력창 테두리 한 줄이면 수백 번이다.
     색이 바로 앞 글자와 같으면 다시 정하지 않고, 불투명한 색이면 직사각형을 `BoxRectBatch` 에 모아 색이 바뀔 때·줄 끝에서 `fill(_ rects:)` 한 번으로 칠한다.
     선·호처럼 직사각형이 아닌 것을 그리기 전에는 모은 것을 먼저 칠해 순서를 지킨다. 반투명이면 겹친 곳이 달라지므로 예전처럼 하나씩 칠한다.
     글자색에 `withAlphaComponent`(같은 알파)를 씌우던 것도 뺐다. iOS 쪽은 그대로다.
