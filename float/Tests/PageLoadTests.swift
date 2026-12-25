import AppKit
import WebKit

/// A local rmv stand-in that can refuse, accept without ever answering, or serve.
final class FakeSite {
    enum Mode { case refuse, hang, serve }
    let port: UInt16
    private let lock = NSLock()
    private var mode = Mode.refuse
    private var paths: [String] = []
    func count(_ path: String) -> Int { lock.withLock { paths.filter { $0 == path }.count } }

    init() {
        let (fd, port) = Self.bound(to: 0)
        close(fd) // Only a closed port refuses; macOS drops connections to one that is bound but not listening.
        self.port = port
    }

    private static func bound(to port: UInt16) -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                precondition(bind(fd, $0, length) == 0)
                getsockname(fd, $0, &length)
            }
        }
        return (fd, UInt16(bigEndian: address.sin_port))
    }

    func become(_ next: Mode) {
        let wasRefusing = lock.withLock { () -> Bool in
            defer { mode = next }
            return mode == .refuse
        }
        guard wasRefusing, next != .refuse else { return }
        let fd = Self.bound(to: port).fd
        precondition(listen(fd, 16) == 0)
        Thread { [self] in while true { answer(accept(fd, nil, nil)) } }.start()
    }

    private func answer(_ client: Int32) {
        Thread { [self] in
            var buffer = [UInt8](repeating: 0, count: 8192)
            let size = read(client, &buffer, buffer.count)
            guard size > 0 else { close(client); return }
            let path = String(decoding: buffer[..<size], as: UTF8.self).split(separator: " ")[1]
            let serving = lock.withLock { () -> Bool in
                paths.append(String(path))
                return mode == .serve
            }
            guard serving else { return } // Held open and never answered, even after the site starts serving.
            let body = """
            <title>rmv</title><h1>rmv</h1><a id=bad href="ftp://example.com/">x</a><iframe srcdoc="x"></iframe><textarea id=note></textarea>
            <script>onload = () => fetch("/shown"); const readyToReload = async () => !note.value</script>
            """
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            _ = reply.withCString { write(client, $0, strlen($0)) }
            close(client)
        }.start()
    }
}

@MainActor
@main
struct PageLoadTests {
    static let site = FakeSite()
    static var checks = 0

    static func main() {
        let name = CommandLine.arguments[1]
        UserDefaults.standard.setVolatileDomain(["homepageURL": "http://127.0.0.1:\(site.port)/"], forName: UserDefaults.argumentDomain)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        Task {
            check("the window opens", await wait(5) { NSApp.windows.contains { $0.title == "RMV Float" } })
            switch name {
            case "window": await windowScenario()
            case "refuse": await unreachableScenario(.refuse)
            case "hang": await unreachableScenario(.hang)
            default: preconditionFailure("unknown scenario \(name)")
            }
            print("PageLoad \(name) passed: \(checks) checks")
            exit(checks > 0 ? 0 : 1)
        }
        withExtendedLifetime(delegate) { app.run() }
    }

    // MARK: Scenarios

    static func windowScenario() async {
        site.become(.serve)
        check("rmv is shown", await wait(5) { site.count("/shown") == 1 })
        let web = webView, content = window.contentView!
        check("example 1: rmv reaches the bottom edge", web.convert(web.bounds, to: content) == content.bounds)
        check("example 1: no text of our own in the window", visibleTexts.isEmpty)
        check("a frame inside the page raises no alert", window.attachedSheet == nil)

        let zoomIn = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == ShortcutAction.zoomIn.title }!
        let size = web.pageZoom
        NSApp.sendAction(zoomIn.action!, to: zoomIn.target, from: zoomIn)
        check("example 5: ⌘+ changes the size", abs(web.pageZoom - size * Zoom.step) < 0.001)
        check("example 5: no zoom text", visibleTexts.isEmpty)

        _ = try? await web.evaluateJavaScript("document.getElementById('bad').click()")
        check("a link that cannot open raises an alert", await wait(3) { window.attachedSheet != nil })
        let sheetTexts = texts(in: window.attachedSheet!.contentView!)
        check("the alert says why: \(sheetTexts)", sheetTexts.contains("This link cannot be opened."))
        window.endSheet(window.attachedSheet!)

        // The page reloads itself after an rmv update, without going through the app.
        site.become(.hang)
        _ = try? await web.evaluateJavaScript("history.replaceState(null, '', '/?repo=a#x'); location.reload()")
        check("example 3: a reload by the page that hangs shows the card", await wait(7) { cardIsUp })
        _ = try? await web.evaluateJavaScript("location.hash = 'y'") // Turns the next try into a jump within the page.
        site.become(.serve)
        check("example 2: and recovers within 10 seconds", await wait(10) { site.count("/shown") == 2 && !cardIsUp })
        check("on the same page, not the homepage", web.url?.query == "repo=a")

        let reload = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == ShortcutAction.reload.title }!
        site.become(.hang)
        _ = try? await web.evaluateJavaScript("note.value = 'before'")
        NSApp.sendAction(reload.action!, to: reload.target, from: reload)
        check("a reload that hangs shows the card", await wait(7) { cardIsUp })
        _ = try? await web.evaluateJavaScript("note.value += ' during'")
        site.become(.serve)
        check("the card goes away within 10 seconds with a draft behind it", await wait(10) { !cardIsUp })
        let draft = try? await web.evaluateJavaScript("note.value") as? String
        check("and the draft is still there: \(draft ?? "")", draft == "before during")

        site.become(.hang)
        NSApp.sendAction(reload.action!, to: reload.target, from: reload)
        _ = await wait(7) { cardIsUp }
        site.become(.serve)
        NSApp.sendAction(reload.action!, to: reload.target, from: reload)
        check("a reload the user asks for loads the page even with a draft", await wait(4) { site.count("/shown") == 3 && !cardIsUp })
    }

    static func unreachableScenario(_ mode: FakeSite.Mode) async {
        site.become(mode)
        // A refusal shows at once; only silence waits for the 5-second limit.
        check("example 3: the card appears", await wait(mode == .refuse ? 3 : 7) { cardIsUp })
        let content = window.contentView!, card = button!.ancestors.last { $0.superview === content }!
        let parts = card.descendants.filter { $0 is NSTextField || $0 is NSButton }.map { $0.convert($0.bounds, to: card) }
        check("example 3: the card has room for its text and button: \(card.bounds.size)", parts.count == 3 && parts.allSatisfy(card.bounds.contains))
        check("example 3: the card is in the middle", abs(card.frame.midX - content.bounds.midX) < 1 && abs(card.frame.midY - content.bounds.midY) < 1)
        let picture = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
        content.cacheDisplay(in: content.bounds, to: picture)
        let corner = picture.colorAt(x: 20, y: 20)!.usingColorSpace(.sRGB)!
        check("the window is dark until rmv is shown: \(corner)", corner.alphaComponent == 1 && corner.brightnessComponent < 0.1)
        check("example 3: the card gives the reason: \(visibleTexts)", visibleTexts.contains { $0.hasPrefix("理由: ") && $0.hasSuffix("・読み直し中") })

        if mode == .hang {
            check("example 3: the reason is the timeout", visibleTexts.contains("理由: 時間切れ・読み直し中"))
            check("example 2: it tries again by itself", await wait(3) { site.count("/") == 2 })
            check("example 3: the card stays up during a retry", cardIsUp)
            button!.performClick(nil)
            check("example 3: the button tries at once", await wait(1) { site.count("/") == 3 })
        }
        check("example 3: the card stays through the retries", await !wait(8) { !cardIsUp })

        site.become(.serve)
        let start = Date()
        check("example 2: rmv is shown within 10 seconds, nothing pressed", await wait(10) { site.count("/shown") > 0 })
        print(String(format: "  %.1f s from reachable to shown", Date().timeIntervalSince(start)))
        check("example 3: the card goes away by itself", await wait(1) { !cardIsUp })
        let loads = site.count("/")
        check("it stops retrying once shown", await !wait(7) { site.count("/") != loads || cardIsUp })
    }

    // MARK: What a person sees

    static var window: NSWindow { NSApp.windows.first { $0.title == "RMV Float" }! }
    static var webView: WKWebView { window.contentView!.descendants.compactMap { $0 as? WKWebView }.first! }
    static var button: NSButton? {
        window.contentView!.descendants.compactMap { $0 as? NSButton }.first { $0.title == "再読み込み" && !$0.isHiddenOrHasHiddenAncestor }
    }
    static var visibleTexts: [String] { texts(in: window.contentView!) }
    static var cardIsUp: Bool { button != nil && visibleTexts.contains("rmv につながりません") }

    static func texts(in view: NSView) -> [String] {
        view.descendants.compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor && !$0.stringValue.isEmpty }.map(\.stringValue)
    }

    static func wait(_ seconds: TimeInterval, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    static func check(_ name: String, _ condition: Bool) {
        checks += 1
        if condition { return }
        print("FAIL \(name)")
        exit(1)
    }
}

private extension NSView {
    var descendants: [NSView] { subviews + subviews.flatMap(\.descendants) }
    var ancestors: [NSView] { superview.map { [$0] + $0.ancestors } ?? [] }
}
