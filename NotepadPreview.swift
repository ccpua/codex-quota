import AppKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

final class NotepadImages: NSObject, WKURLSchemeHandler {
    private static let originalFormats: [UTType] = [.png, .jpeg, .gif, .webP]
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    static func importImage(_ url: URL, into directory: URL) throws -> URL {
        let original = url.resolvingSymlinksInPath()
        let invalidImage = CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
        guard try original.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let sourceType = CGImageSourceGetType(source),
              let format = UTType(sourceType as String), CGImageSourceGetCount(source) > 0 else {
            throw invalidImage
        }

        let file = directory.appendingPathComponent(UUID().uuidString)
        if originalFormats.contains(format), let fileExtension = format.preferredFilenameExtension {
            let attachment = file.appendingPathExtension(fileExtension)
            try FileManager.default.copyItem(at: original, to: attachment)
            return attachment
        }

        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw invalidImage }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        let attachment = file.appendingPathExtension("png")
        try (data as Data).write(to: attachment, options: .atomic)
        return attachment
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "attachment",
                  url.path == "/" + url.lastPathComponent,
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let type = UTType(filenameExtension: url.pathExtension), Self.originalFormats.contains(type),
                  let mime = type.preferredMIMEType else { throw URLError(.badURL) }
            let file = directory.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            let data = try Data(contentsOf: file)
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

final class NotepadPreview: NSObject, WKNavigationDelegate {
    let view: WKWebView
    var markdown = "" { didSet { render() } }

    private let previewWorld = WKContentWorld.world(name: "NotepadPreview")
    private var loaded = false

    init(attachments: URL) throws {
        guard let scriptURL = Bundle.main.url(forResource: "marked", withExtension: "js", subdirectory: "Notepad") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let marked = try String(contentsOf: scriptURL, encoding: .utf8)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(NotepadImages(directory: attachments), forURLScheme: "notepad-image")
        configuration.userContentController.addUserScript(WKUserScript(
            source: marked + "\n" + Self.renderer, injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: previewWorld
        ))
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.loadHTMLString(Self.page, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        render()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        webView.loadHTMLString(Self.page, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.navigationType == .linkActivated {
            if let url, ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        } else {
            decisionHandler(url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }

    private func render() {
        guard loaded else { return }
        view.callAsyncJavaScript("renderNote(markdown)", arguments: ["markdown": markdown],
                                 in: nil, in: previewWorld, completionHandler: nil)
    }

    private static let renderer = #"""
    const escapeHTML = value => value.replace(/[&<>"']/g, ch => ({
        '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    })[ch]);
    const externalURL = (value, schemes) => {
        try {
            const url = new URL(value);
            return schemes.includes(url.protocol) ? url.href : '';
        } catch {
            return '';
        }
    };
    const parser = new marked.Marked({
        breaks: true,
        renderer: {
            html({ text }) {
                return escapeHTML(text);
            },
            link({ href, title, tokens }) {
                const label = this.parser.parseInline(tokens);
                const url = externalURL(href, ['http:', 'https:', 'mailto:']);
                return url ? `<a href="${escapeHTML(url)}" title="${escapeHTML(title ?? '')}">${label}</a>` : label;
            },
            image({ href, title, text }) {
                const attachment = /^(?:\.\/)?Notepad(?:%20| )Images\/([0-9a-f-]{36}\.[a-z0-9]+)$/i.exec(href);
                const url = attachment ? 'notepad-image://attachment/' + attachment[1]
                                       : externalURL(href, ['http:', 'https:']);
                const alt = escapeHTML(text);
                return url ? `<img src="${escapeHTML(url)}" alt="${alt}" title="${escapeHTML(title ?? '')}">` : alt;
            }
        }
    });
    function renderNote(markdown) {
        const preview = document.querySelector('main');
        const scrollTop = document.documentElement.scrollTop;
        try {
            preview.innerHTML = parser.parse(markdown);
        } catch {
            preview.textContent = markdown;
        }
        document.documentElement.scrollTop = scrollTop;
    }
    """#

    private static let page = """
    <!doctype html>
    <html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="referrer" content="no-referrer">
    <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; img-src notepad-image: https: http:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <style>
    :root { color-scheme: light dark; background: Canvas; color: CanvasText; }
    body { font: 14px/1.6 -apple-system, sans-serif; margin: 16px; overflow-wrap: anywhere; }
    main > :first-child { margin-top: 0; }
    main > :last-child { margin-bottom: 0; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.3; }
    p, ul, ol, blockquote, pre, table { margin: 0 0 1em; }
    ul, ol { padding-inline-start: 24px; }
    li > ul, li > ol { margin-bottom: 0; }
    blockquote { border-inline-start: 3px solid GrayText; padding-inline-start: 12px; }
    blockquote > :last-child { margin-bottom: 0; }
    pre, code { background: rgba(127,127,127,.13); border-radius: 4px; }
    code { font: .92em ui-monospace, monospace; padding: 2px 4px; }
    pre { padding: 12px; overflow-x: auto; }
    pre code { padding: 0; background: none; }
    table { display: block; width: max-content; max-width: 100%; overflow-x: auto; border-collapse: collapse; }
    th, td { border: 1px solid GrayText; padding: 4px 8px; }
    th { background: rgba(127,127,127,.13); }
    hr { border: 0; border-top: 1px solid GrayText; }
    img { max-width: 100%; height: auto; vertical-align: middle; }
    </style></head><body><main></main></body></html>
    """
}
