import Observation
import SwiftUI
import WebKit

struct Article: Decodable, Equatable {
    struct Block: Decodable, Equatable {
        enum Kind: String, Decodable { case heading, text, item, code }

        let kind: Kind
        let text: String
    }

    let title: String
    let blocks: [Block]
}

/// Живая страница одной вкладки.
@MainActor @Observable
final class Page: NSObject {
    let id: Int
    let webView: WKWebView
    let content: WKUserContentController

    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isSecure = true
    private(set) var failure: String?
    /// Человек читает и листает вниз: панель сжимается.
    var compact = false

    @ObservationIgnored private weak var model: BrowserModel?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Страница изменилась после последнего снимка.
    @ObservationIgnored var isStale = true
    @ObservationIgnored private var moved = ContinuousClock.now
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var lastOffset = 0.0
    @ObservationIgnored private var lastTitle = ""
    @ObservationIgnored private var committed: URL?
    @ObservationIgnored private var wanted: URL?
    @ObservationIgnored private var files: [ObjectIdentifier: URL] = [:]

    init(id: Int, store: WKWebsiteDataStore, model: BrowserModel?) {
        let configuration = Page.configuration(store)
        self.id = id
        self.model = model
        content = configuration.userContentController
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isFindInteractionEnabled = true
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        watch(\.estimatedProgress)
        watch(\.isLoading)
        watch(\.canGoBack)
        watch(\.canGoForward)
        watch(\.title)
        watch(\.url)
        observations.append(webView.scrollView.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scrolled() }
        })
    }

    static func configuration(_ store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        // Без этого часть сайтов не узнаёт в нас полноценный браузер и отдаёт упрощённую версию.
        configuration.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1"
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = [.audio]
        configuration.preferences.isElementFullscreenEnabled = true
        return configuration
    }

    private func watch<Value>(_ path: KeyPath<WKWebView, Value>) {
        observations.append(webView.observe(path) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    private func refresh() {
        // Присваиваем только новое, чтобы экран не перерисовывался зря.
        if progress != webView.estimatedProgress { progress = webView.estimatedProgress }
        if isLoading != webView.isLoading { isLoading = webView.isLoading }
        if canGoBack != webView.canGoBack { canGoBack = webView.canGoBack }
        if canGoForward != webView.canGoForward { canGoForward = webView.canGoForward }
        let secure = webView.url?.scheme != "http"
        if isSecure != secure { isSecure = secure }
        // Сайты вроде YouTube меняют адрес без загрузки страницы.
        if !webView.isLoading, let url = webView.url, let committed, url != committed, url.host() == committed.host() {
            self.committed = url
            model?.committed(self, url)
        }
        if committed != nil, let title = webView.title, !title.isEmpty, title != lastTitle {
            lastTitle = title
            model?.titled(self, title)
        }
    }

    private func scrolled() {
        let scroll = webView.scrollView
        let offset = scroll.contentOffset.y
        defer { lastOffset = offset }
        guard scroll.isDragging || scroll.isDecelerating else { return }
        snapWhenStill()
        let atEnd = offset + scroll.bounds.height > scroll.contentSize.height - 40
        if offset < 40 || offset < lastOffset - 4 {
            if compact { compact = false }
        } else if offset > lastOffset + 4, !atEnd, !compact {
            compact = true
        }
    }

    /// Снимок делаем, когда прокрутка закончилась, а не в начале жеста: там он вызывал рывок.
    private func snapWhenStill() {
        isStale = true
        moved = .now
        guard resting == nil else { return }
        resting = Task { [weak self] in
            while let page = self, page.moved.duration(to: .now) < .milliseconds(500) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let page = self else { return }
            page.resting = nil
            if let model = page.model, model.active?.id == page.id { model.snap() }
        }
    }

    func start(_ url: URL, state: Data?) {
        if let state {
            model?.applyShield(to: self, for: url)
            committed = url
            webView.interactionState = state
            if webView.url != nil { return }
            committed = nil
        }
        load(url)
    }

    func load(_ url: URL) {
        wanted = url
        failure = nil
        webView.load(URLRequest(url: url))
    }

    func reload() {
        failure = nil
        if webView.url == nil, let wanted { load(wanted) } else { webView.reload() }
    }

    func article() async -> Article? {
        guard let text = try? await webView.callAsyncJavaScript(Reader.script, contentWorld: .defaultClient) as? String,
              let article = try? JSONDecoder().decode(Article.self, from: Data(text.utf8)),
              !article.blocks.isEmpty else { return nil }
        return article
    }

    private func failed(_ error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let error = error as NSError
        // Отмена загрузки и переход в скачивание — не ошибки.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", error.code == 102 { return }
        failure = error.localizedDescription
    }
}

// MARK: - Переходы

extension Page: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if action.shouldPerformDownload { return .download }
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            if action.targetFrame?.isMainFrame == true {
                failure = nil
                wanted = url
                model?.applyShield(to: self, for: url)
            }
            return .allow
        }
        // Чужое приложение открываем только по нажатию человека, а незнакомое ещё и с вопросом.
        guard action.navigationType == .linkActivated, scheme != "javascript", scheme != "file" else { return .cancel }
        let known = ["tel", "mailto", "sms", "facetime"].contains(scheme)
        if known {
            _ = await UIApplication.shared.open(url)
        } else if await Dialog.confirm("Открыть в другом приложении?", "Сайт \(BrowserModel.host(of: webView.url)) хочет открыть ссылку «\(scheme):».", yes: "Открыть") {
            _ = await UIApplication.shared.open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        committed = url
        lastTitle = ""
        compact = false
        isStale = true
        model?.committed(self, url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        refresh()
        guard let model, let url = webView.url else { return }
        if !model.isPrivate(id) { model.icons.look(for: BrowserModel.host(of: url), in: webView) }
        if model.active?.id == id { model.snap() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
}

// MARK: - Загрузки

extension Page: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        // Имя приходит с сайта: оставляем только последнюю часть пути.
        var name = (suggestedFilename as NSString).lastPathComponent
        if name.isEmpty || name.hasPrefix(".") || name == "/" { name = "Файл" }
        let base = (name as NSString).deletingPathExtension
        let type = (name as NSString).pathExtension
        var file = URL.documentsDirectory.appending(path: name)
        var copy = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = URL.documentsDirectory.appending(path: type.isEmpty ? "\(base) \(copy)" : "\(base) \(copy).\(type)")
            copy += 1
        }
        files[ObjectIdentifier(download)] = file
        model?.toast = Toast(text: "Скачивается «\(file.lastPathComponent)»")
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        let file = files.removeValue(forKey: ObjectIdentifier(download))
        model?.toast = Toast(text: "«\(file?.lastPathComponent ?? "Файл")» лежит в «Файлах», папка «Super»")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        files.removeValue(forKey: ObjectIdentifier(download))
        model?.toast = Toast(text: "Не скачалось: \(error.localizedDescription)")
    }
}

// MARK: - Окна и быстрый просмотр

extension Page: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { model?.open(url, from: self) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        await Dialog.tell(frame.securityOrigin.host, message)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await Dialog.confirm(frame.securityOrigin.host, message, yes: "ОК")
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        await Dialog.input(frame.securityOrigin.host, prompt, defaultText)
    }

    /// Долгое нажатие на ссылку: страница поверх страницы.
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement element: WKContextMenuElementInfo, completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void) {
        completionHandler(glance(element.linkURL))
    }

    private func glance(_ link: URL?) -> UIContextMenuConfiguration? {
        guard let url = link, let model, ["http", "https"].contains(url.scheme ?? "") else { return nil }
        let store = webView.configuration.websiteDataStore
        return UIContextMenuConfiguration(identifier: url as NSURL) {
            GlanceController(url: url, store: store, model: model)
        } actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "Открыть вкладкой", image: UIImage(systemName: "plus.square.on.square")) { _ in model.open(url, from: self) },
                UIAction(title: "Открыть в фоне", image: UIImage(systemName: "square.stack")) { _ in model.open(url, background: true, from: self) },
                UIAction(title: "Скопировать адрес", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.url = url },
            ])
        }
    }

    func webView(_ webView: WKWebView, contextMenuForElement element: WKContextMenuElementInfo, willCommitWithAnimator animator: UIContextMenuInteractionCommitAnimating) {
        guard let url = element.linkURL else { return }
        animator.addCompletion { [weak self] in self?.model?.open(url, from: self) }
    }
}

/// Предпросмотр ссылки в отдельном маленьком браузере. В историю не попадает.
final class GlanceController: UIViewController {
    private let web: WKWebView

    init(url: URL, store: WKWebsiteDataStore, model: BrowserModel) {
        let configuration = Page.configuration(store)
        model.shield.apply(to: configuration.userContentController, on: model.snapshot.shield && !model.isTrusted(BrowserModel.host(of: url)))
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 390, height: 640)
        web.load(URLRequest(url: url))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = web }
}
