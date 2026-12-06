import AppKit
import Security
import WebKit

/// Compiled with the production CA loader and navigation delegate by test_webview_tls.py.
@main
struct DshWebTLSProbe {
    @MainActor
    static func main() async {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        let endpoint = URL(string: args[1])!
        let files = DshTLSFiles(home: URL(fileURLWithPath: args[2], isDirectory: true))
        let otherFiles = DshTLSFiles(home: URL(fileURLWithPath: args[3], isDirectory: true))
        let mode = args[4]
        let ca = files.loadLocalCA()
        let expectsNoCA = mode == "unsafe-ca" || mode == "symlink-ca"
        guard (ca == nil) == expectsNoCA, let wrongCA = otherFiles.loadLocalCA() else { exit(1) }
        let origin: URL
        if mode == "other-port" {
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
            components.port = endpoint.port == 1 ? 2 : 1
            origin = components.url!
        } else if mode == "other-host" {
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
            components.host = "localhost"
            origin = components.url!
        } else {
            origin = endpoint
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        let navigation = DshWebNavigation(serviceURL: origin,
                                         localCA: mode == "default" ? nil : mode == "wrong-ca" ? wrongCA : ca)
        let observer = Observer(navigation)
        view.navigationDelegate = observer
        defer { withExtendedLifetime(observer) {} }
        view.load(URLRequest(url: endpoint))
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            if view.title == "dsh-https-fetch-and-wss-ok" {
                print("\(mode): HTTPS navigation, fetch and WSS succeeded")
                if mode != "trusted" { exit(1) }
                return
            }
            if let error = observer.error {
                print("\(mode): navigation rejected (\(error.domain): \(error.code))")
                if mode == "trusted" || error.domain != NSURLErrorDomain
                    || ![NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                         NSURLErrorCancelled, NSURLErrorUserCancelledAuthentication].contains(error.code) {
                    exit(1)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        print("\(mode): timed out (page title: \(view.title ?? "none"))")
        exit(1)
    }

    @MainActor
    private final class Observer: NSObject, WKNavigationDelegate {
        let navigation: DshWebNavigation
        var error: NSError?

        init(_ navigation: DshWebNavigation) { self.navigation = navigation }

        func webView(_ view: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                     completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            navigation.webView(view, didReceive: challenge, completionHandler: completionHandler)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.error = error as NSError
        }
    }
}
