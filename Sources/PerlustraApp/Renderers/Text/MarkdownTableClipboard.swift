import AppKit
import WebKit

/// The same table can paste into a rich editor or into spreadsheet rows and columns.
final class MarkdownTableClipboard: NSObject, WKScriptMessageHandlerWithReply {
    @MainActor
    static func install(on webView: WKWebView) {
        webView.configuration.userContentController.addScriptMessageHandler(Self(), contentWorld: .page, name: "markdownTable")
    }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        MainActor.assumeIsolated {
            guard message.frameInfo.isMainFrame, let table = message.body as? [String: String],
                let html = table["html"], let text = table["text"]
            else { replyHandler(false, nil); return }
            let item = NSPasteboardItem()
            guard item.setString(html, forType: .html), item.setString(text, forType: .string) else { replyHandler(false, nil); return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            replyHandler(pasteboard.writeObjects([item]), nil)
        }
    }
}
