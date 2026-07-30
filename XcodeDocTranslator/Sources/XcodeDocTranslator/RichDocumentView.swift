import AppKit
import SwiftUI
import WebKit

struct RichDocumentView: NSViewRepresentable {
    let html: String
    let baseURL: URL?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.underPageBackgroundColor = .clear
        webView.allowsMagnification = true
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let preparedHTML = Self.preparedHTML(html)
        let signature = preparedHTML + (baseURL?.absoluteString ?? "")
        guard signature != context.coordinator.loadedSignature else { return }

        context.coordinator.loadedSignature = signature
        webView.loadHTMLString(
            preparedHTML,
            baseURL: Self.displayBaseURL(from: baseURL)
        )
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private static func preparedHTML(_ source: String) -> String {
        let stylesheet = """
        <style id="xcode-doc-translator-style">
          :root {
            color-scheme: dark;
            --doc-background: #1f1f1f;
            --doc-surface: #2c2c2e;
            --doc-surface-raised: #34383a;
            --doc-border: rgba(255, 255, 255, .14);
            --doc-text: #f5f5f7;
            --doc-secondary: #c7c7cc;
            --doc-tertiary: #98989d;
            --doc-link: #4aa8ff;
            --doc-hero-start: #06477f;
            --doc-hero-end: #001d38;
            --doc-code: #26282a;
          }
          html {
            min-height: 100%;
            background: var(--doc-background) !important;
          }
          body {
            box-sizing: border-box;
            min-height: 100vh;
            margin: 0 !important;
            padding: 0 0 64px !important;
            background:
              linear-gradient(
                135deg,
                var(--doc-hero-start) 0,
                var(--doc-hero-end) 230px,
                var(--doc-background) 230px,
                var(--doc-background) 100%
              ) !important;
            color: var(--doc-text) !important;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text",
              "PingFang SC", "Helvetica Neue", sans-serif !important;
            font-size: 15px !important;
            font-weight: 400;
            line-height: 1.56;
            letter-spacing: -.006em;
            overflow-wrap: break-word;
            -webkit-font-smoothing: antialiased;
          }
          article.xcode-documentation,
          body > main,
          body > article {
            position: relative;
            box-sizing: border-box;
            width: min(100%, 980px);
            margin: 0 auto !important;
            padding: 30px 42px 72px !important;
          }
          article.xcode-documentation > p:first-of-type {
            margin: 0 0 8px;
            color: #afc6dc !important;
            font-size: 13px !important;
            font-weight: 500;
          }
          article.xcode-documentation > h1 {
            max-width: 760px;
            margin: 0 0 7px !important;
            color: #fff !important;
            font-family: "SF Pro Display", -apple-system, "PingFang SC", sans-serif !important;
            font-size: 34px !important;
            font-weight: 700 !important;
            letter-spacing: -.025em;
          }
          article.xcode-documentation > h1 + p {
            max-width: 760px;
            margin: 0 0 15px !important;
            color: #fff !important;
            font-size: 17px !important;
            font-weight: 600;
            line-height: 1.4;
          }
          article.xcode-documentation > h2:first-of-type {
            margin-top: 72px !important;
          }
          p, li, dd, dt, td, th, figcaption {
            color: var(--doc-text) !important;
          }
          body :where(div, section, article, span, strong, em) {
            color: inherit !important;
          }
          h1, h2, h3, h4, h5, h6 {
            color: var(--doc-text) !important;
            font-family: "SF Pro Display", -apple-system, "PingFang SC", sans-serif !important;
            line-height: 1.2;
            letter-spacing: -.018em;
            scroll-margin-top: 18px;
          }
          h1 { font-size: 34px !important; font-weight: 700 !important; }
          h2 {
            margin: 34px 0 13px !important;
            font-size: 26px !important;
            font-weight: 700 !important;
          }
          h3 {
            margin: 29px 0 11px !important;
            font-size: 20px !important;
            font-weight: 650 !important;
          }
          h4 {
            margin: 24px 0 9px !important;
            font-size: 17px !important;
            font-weight: 650 !important;
          }
          h5, h6 {
            margin: 20px 0 8px !important;
            font-size: 15px !important;
            font-weight: 650 !important;
          }
          p, ul, ol, dl, blockquote, table, figure {
            margin-top: .55em;
            margin-bottom: 1em;
          }
          p { max-width: 760px; }
          a {
            color: var(--doc-link) !important;
            font-weight: 500;
            text-decoration: none;
          }
          a:hover { text-decoration: underline; }
          img, video, svg, canvas {
            display: block;
            max-width: 100% !important;
            height: auto !important;
            margin: 20px auto;
            border-radius: 10px;
          }
          pre {
            overflow-x: auto;
            padding: 16px 18px;
            border: 1px solid var(--doc-border);
            border-radius: 9px;
            background: var(--doc-code) !important;
            color: #f2f2f7 !important;
            white-space: pre;
          }
          code, kbd, samp, pre {
            font-family: "SFMono-Regular", "SF Mono", Menlo, monospace !important;
            font-size: .91em !important;
          }
          :not(pre) > code, kbd {
            padding: .12em .34em;
            border-radius: 4px;
            background: rgba(255, 255, 255, .1) !important;
            color: #ff9f70 !important;
          }
          table { width: 100%; border-collapse: collapse; }
          th, td {
            padding: 9px 12px;
            border-bottom: 1px solid var(--doc-border);
            text-align: left;
            vertical-align: top;
          }
          th {
            color: var(--doc-secondary) !important;
            font-size: 13px !important;
            font-weight: 600;
          }
          html[dir="rtl"] body { direction: rtl; text-align: right; }
          html[dir="rtl"] th,
          html[dir="rtl"] td { text-align: right; }
          html[dir="rtl"] .language-switcher {
            right: auto;
            left: 42px;
          }
          html[dir="rtl"] blockquote {
            margin-right: 0;
            padding-right: 15px;
            padding-left: 0;
            border-right: 3px solid var(--doc-border);
            border-left: 0;
          }
          blockquote {
            margin-left: 0;
            padding-left: 15px;
            border-left: 3px solid var(--doc-border);
            color: var(--doc-secondary) !important;
          }
          .language-switcher {
            position: absolute;
            top: 30px;
            right: 42px;
            color: #d5e5f3 !important;
            font-size: 12px !important;
          }
          .language-switcher p {
            margin: 0;
            color: inherit !important;
          }
          .language-switcher a {
            margin-left: 9px;
            color: #fff !important;
            text-decoration: underline;
          }
          .availability {
            max-width: 780px;
            color: #d5e5f3 !important;
            font-size: 12px !important;
            line-height: 1.45;
          }
          .availability p {
            margin: 0 !important;
            color: inherit !important;
          }
          .link-grid {
            display: grid;
            grid-template-columns: repeat(2, minmax(0, 1fr));
            gap: 14px;
            max-width: 760px;
            margin: 20px 0 30px;
          }
          .link-grid > .link-card {
            box-sizing: border-box;
            min-height: 76px;
            margin: 0 !important;
            padding: 17px 18px;
            border: 1px solid var(--doc-border);
            border-radius: 10px;
            background: var(--doc-surface-raised) !important;
          }
          .link-grid > .link-card > a {
            display: block;
            color: var(--doc-text) !important;
            font-size: 16px !important;
            font-weight: 650;
          }
          .documentation-section > p:has(> a:first-child) {
            box-sizing: border-box;
            max-width: 760px;
            padding: 13px 0 15px;
            border-bottom: 1px solid var(--doc-border);
            color: var(--doc-secondary) !important;
          }
          .documentation-section > p:has(> a:first-child) > a:first-child {
            display: block;
            margin-bottom: 4px;
            font-size: 16px !important;
            font-weight: 600;
          }
          .callout {
            margin: 18px 0;
            padding: 15px 17px;
            border: 1px solid var(--doc-border);
            border-left: 4px solid -apple-system-orange;
            border-radius: 9px;
            background: var(--doc-surface) !important;
          }
          .callout > p:first-child { margin-top: 0; }
          .callout > p:last-child { margin-bottom: 0; }
          hr { border: 0; border-top: 1px solid var(--doc-border); }
          @media (max-width: 720px) {
            body {
              background:
                linear-gradient(
                  135deg,
                  var(--doc-hero-start) 0,
                  var(--doc-hero-end) 245px,
                  var(--doc-background) 245px,
                  var(--doc-background) 100%
                ) !important;
            }
            article.xcode-documentation,
            body > main,
            body > article {
              padding: 26px 24px 56px !important;
            }
            .language-switcher {
              position: static;
              margin-bottom: 18px;
            }
            .link-grid { grid-template-columns: 1fr; }
            article.xcode-documentation > h1 { font-size: 30px !important; }
          }
        </style>
        """

        if let headEnd = source.range(
            of: "</head>",
            options: [.caseInsensitive]
        ) {
            var document = source
            document.insert(contentsOf: stylesheet, at: headEnd.lowerBound)
            return document
        }

        return """
        <!doctype html>
        <html>
          <head>
            <meta charset="utf-8">
            \(stylesheet)
          </head>
          <body>
            \(source)
          </body>
        </html>
        """
    }

    private static func displayBaseURL(from sourceURL: URL?) -> URL? {
        guard let sourceURL,
              sourceURL.scheme?.lowercased() == "doc",
              sourceURL.path.hasPrefix("/documentation/") else {
            return sourceURL
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "developer.apple.com"
        components.path = sourceURL.path
        components.query = sourceURL.query
        return components.url
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedSignature = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            if url.fragment != nil,
               url.deletingLastPathComponent() == webView.url?.deletingLastPathComponent() {
                decisionHandler(.allow)
                return
            }

            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }
    }
}
