// swiftc tools/screens/wk-snapshot.swift -o /private/tmp/wk-snapshot
// /private/tmp/wk-snapshot 4322 420 0.72 /private/tmp/composer
// Use a local RMV test server with sample data and stubbed external commands.
import AppKit
import WebKit

@MainActor
final class Snapshot: NSObject, WKNavigationDelegate {
    private let url: URL
    private let prefix: String
    private let width: Int
    private let zoom: Double
    private let height = 800
    private var webView: WKWebView!

    init(port: Int, width: Int, zoom: Double, prefix: String) {
        self.url = URL(string: "http://127.0.0.1:\(port)/?look=new")!
        self.width = width
        self.zoom = zoom
        self.prefix = prefix
    }

    func start() throws {
        let storeURL = URL(fileURLWithPath: "/private/tmp/rmv-wk-rules-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: false)
        let store = WKContentRuleListStore(url: storeURL)!
        let rules = """
        [
          {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^http://127[.]0[.]0[.]1:\(url.port!)/"},"action":{"type":"ignore-previous-rules"}}
        ]
        """
        store.compileContentRuleList(forIdentifier: "fixture-only", encodedContentRuleList: rules) { list, error in
            guard let list else { fail("Content rules: \(String(describing: error))") }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(list)
            self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: self.width, height: self.height), configuration: config)
            self.webView.pageZoom = self.zoom
            self.webView.navigationDelegate = self
            self.webView.load(URLRequest(url: self.url))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = action.request.url
        let allowed = target?.scheme == url.scheme && target?.host == url.host && target?.port == url.port
        decisionHandler(allowed && action.request.httpMethod == "GET" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        measure()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail("Navigation: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail("Navigation: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail("WKWebView content process terminated")
    }

    private func measure() {
        webView.evaluateJavaScript("""
        (() => {
          const send = document.querySelector("#csend:enabled");
          if (!send?.getBoundingClientRect().width || !document.querySelector("#key-open")) return null;
          const boxes = {};
          for (const selector of ["#csend", "#cbar", "#ctext", "#cattach", "#key-open", "#cform", "#cact", "#tstat",
                                  ".cpick[data-cmd=model]", ".cpick[data-cmd=effort]"]) {
            boxes[selector] = document.querySelector(selector).getBoundingClientRect().toJSON();
          }
          return JSON.stringify({
            boxes, innerWidth, innerHeight, devicePixelRatio, wide: document.documentElement.classList.contains("wide"),
            paddingBottom: getComputedStyle(document.querySelector("#cbar")).paddingBottom,
            sendOpacity: getComputedStyle(send).opacity
          });
        })()
        """) { result, error in
            if let error { fail("Reading rectangles: \(error.localizedDescription)") }
            guard let json = result as? String else {
                // RMV enables the button after selecting a conversation from the fixture.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.measure() }
                return
            }
            self.capture(json)
        }
    }

    private func capture(_ json: String) {
        webView.takeSnapshot(with: nil) { image, error in
            guard let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let png = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]) else {
                fail("PNG snapshot: \(String(describing: error))")
            }
            do {
                var report = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
                report["viewWidth"] = self.width
                report["viewHeight"] = self.height
                report["pageZoom"] = self.webView.pageZoom
                report["magnification"] = self.webView.magnification
                report["pngWidth"] = pixels.width
                report["pngHeight"] = pixels.height
                let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                try png.write(to: URL(fileURLWithPath: self.prefix + ".png"), options: .atomic)
                try data.write(to: URL(fileURLWithPath: self.prefix + ".json"), options: .atomic)
                exit(0)
            } catch {
                fail(error.localizedDescription)
            }
        }
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
let usage = "Usage: wk-snapshot <port above 4321> <width in points> <page zoom> <output prefix>"
if Array(args.dropFirst()) == ["--help"] {
    print(usage)
    exit(0)
}
guard args.count == 5, let port = Int(args[1]), (4322...65535).contains(port),
      let width = Int(args[2]), width > 0, let zoom = Double(args[3]), zoom.isFinite, zoom > 0,
      !args[4].isEmpty else { fail(usage) }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let snapshot = Snapshot(port: port, width: width, zoom: zoom, prefix: args[4])
    do {
        try snapshot.start()
    } catch {
        fail(error.localizedDescription)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
        fail("Timed out waiting for WKWebView and a visible, enabled #csend in the fixture")
    }
    app.run()
}
