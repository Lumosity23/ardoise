import Cocoa
import FlutterMacOS
import WebKit

/// The two web pages of the app:
///  - the board, laid over the Flutter view, on the channel `ardoise/web`
///    (see lib/atlas/prof/ardoise_window.dart);
///  - the same page where nobody sees it and the teacher's scripts are
///    rehearsed, on the channel `ardoise/coulisse`
///    (see lib/atlas/harness/hidden_page.dart).
class ArdoiseWeb: NSObject {
  private let board: ArdoiseBoard
  private let backstage: ArdoiseBackstage

  init(messenger: FlutterBinaryMessenger, view: NSView) {
    board = ArdoiseBoard(messenger: messenger, view: view)
    backstage = ArdoiseBackstage(messenger: messenger)
  }
}

private func text(_ call: FlutterMethodCall, _ key: String) -> String {
  (call.arguments as? [String: Any])?[key] as? String ?? ""
}

private func number(_ call: FlutterMethodCall, _ key: String) -> Int {
  (call.arguments as? [String: Any])?[key] as? Int ?? 0
}

// ------------------------------------------------------------------ the board

private class ArdoiseBoard: NSObject, WKNavigationDelegate, WKUIDelegate {
  private let channel: FlutterMethodChannel
  private unowned let view: NSView
  private var web: WKWebView?
  private var site: String?  // the only one that opens here

  init(messenger: FlutterBinaryMessenger, view: NSView) {
    self.view = view
    channel = FlutterMethodChannel(name: "ardoise/web", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in self?.onCall(call, result) }
  }

  private func onCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "cookie":
      return cookie(text(call, "url"), result)
    case "load":
      guard let url = URL(string: text(call, "url")) else {
        return result(FlutterError(code: "url", message: nil, details: nil))
      }
      site = url.host
      let web = self.web ?? create()
      let color = UInt32(text(call, "background").dropFirst(), radix: 16) ?? 0xFFFFFF
      web.underPageBackgroundColor = NSColor(
        red: CGFloat(color >> 16 & 255) / 255, green: CGFloat(color >> 8 & 255) / 255,
        blue: CGFloat(color & 255) / 255, alpha: 1)
      web.load(URLRequest(url: url))
    case "show":
      guard let web = web else { break }
      let height = CGFloat(number(call, "height"))
      let top = CGFloat(number(call, "y"))
      // Flutter counts from the top, and a plain view from the bottom
      let y = view.isFlipped ? top : view.bounds.height - top - height
      web.frame = NSRect(
        x: CGFloat(number(call, "x")), y: y, width: CGFloat(number(call, "width")), height: height)
      web.autoresizingMask = [.width, .height]
      if web.isHidden {
        web.isHidden = false
        view.window?.makeFirstResponder(web)
      }
    case "hide":
      hide()  // a page of the app is over the board, which stays as it is
    case "close":
      // so that the server no longer counts this screen
      web?.load(URLRequest(url: URL(string: "about:blank")!))
      hide()
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private func hide() {
    guard let web = web, !web.isHidden else { return }
    web.isHidden = true
    view.window?.makeFirstResponder(view)
  }

  private func create() -> WKWebView {
    let options = WKWebViewConfiguration()
    options.mediaTypesRequiringUserActionForPlayback = []
    let web = WKWebView(frame: view.bounds, configuration: options)
    web.navigationDelegate = self
    web.uiDelegate = self
    web.isHidden = true
    view.addSubview(web)
    self.web = web
    return web
  }

  /// Tells Dart how the page went: an HTTP status, or 0 without a network.
  private func report(_ status: Int, _ url: URL?) {
    channel.invokeMethod("loaded", arguments: ["status": status, "path": url?.path ?? ""])
  }

  func webView(
    _ web: WKWebView, decidePolicyFor answer: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    decisionHandler(.allow)
    if answer.isForMainFrame, let reply = answer.response as? HTTPURLResponse {
      report(reply.statusCode, reply.url)
    }
  }

  func webView(
    _ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
  ) {
    let problem = error as NSError
    // a page replaced by the next one, or stopped by us, is not a failure
    if problem.domain == NSURLErrorDomain && problem.code == NSURLErrorCancelled { return }
    if problem.domain == "WebKitErrorDomain" && problem.code == 102 { return }
    report(0, web.url)
  }

  func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
    web.reload()  // what was written is in the journal: the page finds it again
  }

  /// Other sites open in the browser. The folders and the teacher's sessions
  /// are the app's.
  func webView(
    _ web: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = action.request.url, url.scheme == "http" || url.scheme == "https" else {
      return decisionHandler(.allow)
    }
    if url.host == site {
      if url.path == "/hall" || url.path == "/claude" {
        decisionHandler(.cancel)
        channel.invokeMethod(String(url.path.dropFirst()), arguments: nil)
      } else {
        decisionHandler(.allow)
      }
      return
    }
    decisionHandler(.cancel)
    if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
  }

  func webView(
    _ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let url = action.request.url, url.host == site {
      web.load(action.request)
    }
    return nil
  }

  /// Answers with the header a request to that address would have.
  private func cookie(_ address: String, _ result: @escaping FlutterResult) {
    let host = URL(string: address)?.host ?? ""
    WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
      let own = cookies.filter { cookie in
        let domain = cookie.domain
        return domain.hasPrefix(".")
          ? ("." + host).hasSuffix(domain) : domain == host
      }
      result(own.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
    }
  }
}

// ------------------------------------------------------------- the rehearsals

private class ArdoiseBackstage: NSObject, WKNavigationDelegate {
  private let channel: FlutterMethodChannel
  private var stage: NSWindow?
  private var web: WKWebView?
  private var opening: FlutterResult?  // answered once the page is there
  private var size = NSSize(width: 1280, height: 900)

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "ardoise/coulisse", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in self?.onCall(call, result) }
  }

  private func onCall(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "ouvrir":
      opened("replaced")
      guard let url = URL(string: text(call, "url")) else {
        return result(FlutterError(code: "page", message: "no address", details: nil))
      }
      opening = result
      (web ?? create()).load(URLRequest(url: url))
    case "taille":
      size = NSSize(width: number(call, "w"), height: number(call, "h"))
      stage?.setContentSize(size)
      result(nil)
    case "appel":
      run(text(call, "code"), result)
    case "photo":
      photograph(result)
    case "fermer":
      close()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// A page only draws in a window that can be seen. The app's may be hidden,
  /// as it teaches on the other devices too (see `AtelierHost`): this one is
  /// over everything, so clear that nobody sees it, and lets the mouse through.
  private func create() -> WKWebView {
    let options = WKWebViewConfiguration()
    options.websiteDataStore = .nonPersistent()
    if #available(macOS 14.0, *) {
      options.preferences.inactiveSchedulingPolicy = .none
    }
    let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: options)
    web.navigationDelegate = self
    let stage = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
      defer: false)
    stage.isReleasedWhenClosed = false
    stage.alphaValue = 0.004
    stage.hasShadow = false
    stage.ignoresMouseEvents = true
    stage.level = .floating
    stage.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary,
    ]
    stage.isExcludedFromWindowsMenu = true
    stage.setAccessibilityElement(false)
    stage.contentView = web
    stage.orderFrontRegardless()
    self.stage = stage
    self.web = web
    return web
  }

  private func opened(_ problem: String?) {
    guard let result = opening else { return }
    opening = nil
    result(problem.map { FlutterError(code: "page", message: $0, details: nil) })
  }

  func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { opened(nil) }

  func webView(
    _ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
  ) {
    if (error as NSError).code != NSURLErrorCancelled { opened(error.localizedDescription) }
  }

  func webViewWebContentProcessDidTerminate(_ web: WKWebView) { close() }

  private func run(_ code: String, _ result: @escaping FlutterResult) {
    guard let web = web else {
      return result(FlutterError(code: "page", message: "closed", details: nil))
    }
    web.callAsyncJavaScript(
      "return JSON.stringify((await (\(code))) ?? null)", arguments: [:], in: nil, in: .page
    ) { answer in
      switch answer {
      case .success(let json):
        result(json as? String)
      case .failure(let error):
        let info = (error as NSError).userInfo
        let said = info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
        result(FlutterError(code: "js", message: said, details: nil))
      }
    }
  }

  /// A pixel of the page is one of the picture, whatever the screen.
  private func photograph(_ result: @escaping FlutterResult) {
    guard let web = web else {
      return result(FlutterError(code: "page", message: "closed", details: nil))
    }
    let size = self.size
    web.takeSnapshot(with: nil) { image, error in
      guard let image = image,
        let pixels = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: pixels)
      else {
        return result(
          FlutterError(code: "photo", message: error?.localizedDescription, details: nil))
      }
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      context.imageInterpolation = .high
      image.draw(in: NSRect(origin: .zero, size: size))
      NSGraphicsContext.restoreGraphicsState()
      guard let png = pixels.representation(using: .png, properties: [:]) else {
        return result(FlutterError(code: "photo", message: "no picture", details: nil))
      }
      result(FlutterStandardTypedData(bytes: png))
    }
  }

  private func close() {
    opened("closed")
    web?.navigationDelegate = nil
    web?.stopLoading()
    web = nil
    stage?.close()
    stage = nil
  }
}
