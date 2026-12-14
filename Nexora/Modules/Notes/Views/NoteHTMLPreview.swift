import AppKit
import SwiftUI
import WebKit

/// Builds the standalone document used by the read-only note preview.
///
/// JavaScript is disabled on the web view, and the CSP below blocks every
/// network or local-file load except inline styles and `data:` images. That
/// keeps Apple Notes HTML visually rich without letting a note fetch remote
/// resources or navigate the preview.
enum NoteHTMLDocument {
    static func make(contentHTML: String, title: String = "") -> String {
        let body = NoteHTMLNormalizer.normalize(contentHTML, title: title)

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; media-src data:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none';">
        <style>\(style)</style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }

    private static let style = """
    :root {
      color-scheme: light dark;
    }
    * {
      box-sizing: border-box;
    }
    html, body {
      margin: 0;
      padding: 0;
      background: transparent;
    }
    body {
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
      font-size: 14px;
      line-height: 1.55;
      color: #1c1c1e;
      padding: 20px 24px 48px;
      overflow-x: hidden;
      overflow-wrap: break-word;
      -webkit-font-smoothing: antialiased;
      -webkit-text-size-adjust: 100%;
    }
    p {
      margin: 0.55em 0;
    }
    h1, h2, h3, h4, h5, h6,
    .h1, .h2, .h3, .h4, .h5, .h6 {
      margin: 0;
      line-height: 1.25;
      font-weight: 650;
    }
    h1, .h1 { font-size: 1.6em; }
    h2, .h2 { font-size: 1.38em; }
    h3, .h3 { font-size: 1.2em; }
    h4, .h4 { font-size: 1.08em; }
    h5, .h5, h6, .h6 { font-size: 1em; }
    ul, ol {
      margin: 0.55em 0;
      padding-left: 1.5em;
    }
    li {
      margin: 0.2em 0;
    }
    a {
      color: #2f62e0;
      text-decoration: none;
    }
    a:hover {
      text-decoration: underline;
    }
    img {
      max-width: 100%;
      height: auto;
      border-radius: 6px;
    }
    table {
      border-collapse: collapse;
      margin: 12px 0;
      max-width: none;
    }
    .table-wrap {
      margin: 10px 0;
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
    }
    .table-wrap table {
      margin: 0;
    }
    th, td {
      border: 1px solid rgba(60, 60, 67, 0.22);
      padding: 6px 9px;
      vertical-align: top;
      text-align: left;
    }
    th {
      background: rgba(118, 118, 128, 0.10);
      font-weight: 600;
      white-space: nowrap;
    }
    tr:nth-child(even) td {
      background: rgba(118, 118, 128, 0.035);
    }
    blockquote {
      margin: 0.8em 0;
      padding: 0.1em 0 0.1em 14px;
      border-left: 3px solid rgba(60, 60, 67, 0.25);
      color: #55555a;
    }
    pre, code {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.92em;
    }
    pre {
      padding: 12px 14px;
      border-radius: 8px;
      background: rgba(118, 118, 128, 0.12);
      overflow-x: auto;
      white-space: pre-wrap;
    }
    code {
      padding: 0.1em 0.3em;
      border-radius: 4px;
      background: rgba(118, 118, 128, 0.12);
    }
    pre code {
      padding: 0;
      background: transparent;
    }
    .attachment {
      display: inline-block;
      padding: 2px 8px;
      border-radius: 5px;
      background: rgba(118, 118, 128, 0.14);
      font-size: 0.92em;
    }
    hr {
      border: 0;
      border-top: 1px solid rgba(60, 60, 67, 0.20);
      margin: 1.4em 0;
    }
    input[type="checkbox"] {
      margin-right: 6px;
    }
    @media (prefers-color-scheme: dark) {
      body {
        color: #f2f2f7;
      }
      a {
        color: #8ab4ff;
      }
      th {
        background: rgba(255, 255, 255, 0.06);
      }
      th, td {
        border-color: rgba(255, 255, 255, 0.16);
      }
      tr:nth-child(even) td {
        background: rgba(255, 255, 255, 0.025);
      }
      blockquote {
        border-color: rgba(255, 255, 255, 0.22);
        color: #c7c7cc;
      }
      pre, code {
        background: rgba(255, 255, 255, 0.08);
      }
      pre code {
        background: transparent;
      }
      .attachment {
        background: rgba(255, 255, 255, 0.10);
      }
      hr {
        border-color: rgba(255, 255, 255, 0.16);
      }
    }
    """
}

/// Read-only, sandboxed rendering of the cached Apple Notes HTML.
///
/// Only one instance exists for the selected note. It uses a non-persistent
/// data store and is torn down when the view disappears, so browsing notes does
/// not accumulate web views or their caches.
struct NoteHTMLPreview: NSViewRepresentable {
    let contentHTML: String
    let title: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isInspectable = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = true
        webView.underPageBackgroundColor = .clear

        context.coordinator.load(html: contentHTML, title: title, in: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.load(html: contentHTML, title: title, in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private var loadedHTML: String?
        private var loadedTitle: String?

        func load(html: String, title: String, in webView: WKWebView) {
            guard loadedHTML != html || loadedTitle != title else { return }

            loadedHTML = html
            loadedTitle = title
            webView.loadHTMLString(
                NoteHTMLDocument.make(contentHTML: html, title: title),
                baseURL: nil
            )
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            let scheme = url?.scheme?.lowercased()

            // The initial `loadHTMLString` and same-document anchors use
            // `about:`. Everything else is blocked.
            if scheme == "about" {
                decisionHandler(.allow)
                return
            }

            if navigationAction.navigationType == .linkActivated,
               let url,
               scheme == "http" || scheme == "https" {
                NSWorkspace.shared.open(url)
            }

            decisionHandler(.cancel)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }
    }
}
