/*
MIT License

Copyright (c) 2026 DesignByMind LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

// Titanium SDK — Apache-2.0. UIKit rendering adapted from TiToasts; see
// maintainer-docs/ios-notification.md for the retained MIT attribution.
import TitaniumKit
import UIKit

/// SDK facade: reusable proxy, with a separate one-shot presentation per show.
@objc(TiUINotificationProxy)
class TiUINotificationProxy: TiProxy {
  fileprivate weak var overlay: TiNotificationOverlay?
  fileprivate var presentationID: String?

  override func apiName() -> String! { "Ti.UI.Notification" }

  override func _init(withProperties properties: [AnyHashable: Any]!) {
    for key in ["duration", "xOffset", "yOffset", "horizontalMargin", "verticalMargin"] {
      initializeProperty(key, defaultValue: 0)
    }
    initializeProperty("position", defaultValue: "bottom")
    super._init(withProperties: properties)
  }

  @objc(show:)
  func show(_ arguments: [Any]?) {
    TiThreadPerformOnMainThread({
      // Repeated show while visible is idempotent. Properties are read on each
      // new presentation; a completed proxy can be shown again.
      guard self.presentationID == nil else { return }
      let explicitWindow = self.value(forKey: "window") as? TiWindowProxy
      let app = explicitWindow?.owningInstance() ?? self.owningInstance()
      let controller = app?.controller
      let presented = controller?.topPresentedController()
      let host: UIView?
      if let window = explicitWindow {
        host = window.viewAttached() ? window.view : nil
      } else {
        let rootHost = controller?.topWindowProxyView()
        var visible = presented
        // Titanium navigation containers expose their UINavigationController
        // through TiTab. Root windows are not always UIKit child controllers.
        if visible === controller, let proxy = (rootHost as? TiUIView)?.proxy {
          if let tab = proxy as? TiTab { visible = tab.controller() }
          else if let group = proxy as? TiTabGroup {
            var responder: UIResponder? = group.tabbar()
            while let current = responder {
              if let tabs = current as? UITabBarController { visible = tabs; break }
              responder = current.next
            }
          }
        }
        while let current = visible {
          let next: UIViewController?
          if let navigation = current as? UINavigationController {
            next = navigation.visibleViewController
          } else if let tabs = current as? UITabBarController {
            next = tabs.selectedViewController
          } else if let titanium = current as? TiViewController,
            let tab = titanium.proxy() as? TiTab {
            next = tab.controller()
          } else { next = nil }
          guard let next, next !== current else { break }
          visible = next
        }
        host = visible === controller ? rootHost : visible?.view
      }
      guard let host, let nativeWindow = host.window,
        nativeWindow.windowScene?.activationState == .foregroundActive else {
        NSLog("[WARN] Ti.UI.Notification.show() requires an open foreground window.")
        return
      }
      TiNotificationOverlay.forHost(host).show(self)
    }, false)
  }

  @objc(setMessage:)
  func setMessage(_ value: Any?) {
    replaceValue(value, forKey: "message", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateMessage(self, value: TiUtils.stringValue(value) ?? "")
    }, false)
  }

  @objc(setPosition:)
  func setPosition(_ value: Any?) {
    replaceValue(value, forKey: "position", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "position", value: value)
    }, false)
  }

  @objc(setXOffset:)
  func setXOffset(_ value: Any?) {
    replaceValue(value, forKey: "xOffset", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "xOffset", value: value)
    }, false)
  }

  @objc(setYOffset:)
  func setYOffset(_ value: Any?) {
    replaceValue(value, forKey: "yOffset", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "yOffset", value: value)
    }, false)
  }

  @objc(setHorizontalMargin:)
  func setHorizontalMargin(_ value: Any?) {
    replaceValue(value, forKey: "horizontalMargin", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "horizontalMargin", value: value)
    }, false)
  }

  @objc(setVerticalMargin:)
  func setVerticalMargin(_ value: Any?) {
    replaceValue(value, forKey: "verticalMargin", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "verticalMargin", value: value)
    }, false)
  }

  @objc(setBottomOffset:)
  func setBottomOffset(_ value: Any?) {
    replaceValue(value, forKey: "bottomOffset", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "bottomOffset", value: value)
    }, false)
  }

  @objc(setKeyboardOffset:)
  func setKeyboardOffset(_ value: Any?) {
    replaceValue(value, forKey: "keyboardOffset", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "keyboardOffset", value: value)
    }, false)
  }

  @objc(setGlassTintOpacity:)
  func setGlassTintOpacity(_ value: Any?) {
    replaceValue(value, forKey: "glassTintOpacity", notification: false)
    TiThreadPerformOnMainThread({ [weak self] in
      guard let self else { return }
      self.overlay?.updateLayout(self, key: "glassTintOpacity", value: value)
    }, false)
  }

  @objc(hide:)
  func hide(_ arguments: [Any]?) {
    TiThreadPerformOnMainThread({
      self.overlay?.dismiss(self, reason: "programmatic", animated: true)
    }, false)
  }

  fileprivate func options() -> [String: Any] {
    let keys = ["message", "title", "symbol", "symbolWeight", "tintColor", "actionSymbol", "actionSymbolWeight",
      "actionBackgroundColor", "actionSymbolColor", "dismissOnClick", "position",
      "xOffset", "yOffset", "horizontalMargin", "verticalMargin", "topOffset",
      "bottomOffset", "keyboardOffset", "toastWidth", "glassTintOpacity", "softBackground",
      "entranceDuration", "entranceScale", "entranceBounce", "duration", "timeout"]
    var result: [String: Any] = [:]
    for key in keys {
      if let value = value(forKey: key), !(value is NSNull) { result[key] = value }
    }
    return result
  }

  fileprivate func completed(id: String, reason: String) {
    guard presentationID == id else { return }
    presentationID = nil
    overlay = nil
    // The old presentation remains retained until after callbacks, including
    // reentrant show() from a completed listener.
    fireEvent("completed", with: ["id": id, "reason": reason, "notification": self])
    if presentationID == nil { forgetSelf() }
  }
}

private func number(_ options: [String: Any], _ key: String, _ fallback: Double) -> Double {
  let value = TiUtils.doubleValue(options[key], def: fallback)
  return value.isFinite ? value : fallback
}

private final class TiNotificationEntry {
  let proxy: TiUINotificationProxy
  let id = UUID().uuidString
  var options: [String: Any]
  let card: TiNotificationCard
  var timer: DispatchWorkItem?
  var reason: String?
  var top: Bool { (TiUtils.stringValue(options["position"]) ?? "bottom").lowercased() == "top" }

  init(_ proxy: TiUINotificationProxy) {
    self.proxy = proxy
    options = proxy.options()
    card = TiNotificationCard(options: options, opacity: CGFloat(min(1, max(0,
      number(options, "glassTintOpacity", 0)))))
  }
  deinit { timer?.cancel() }
}

/// One touch-through overlay per hosting view. The host owns its lifetime;
/// weak keys AND values prevent the registry from retaining closed windows.
private final class TiNotificationOverlay: UIView {
  private static let hosts = NSMapTable<UIView, TiNotificationOverlay>.weakToWeakObjects()
  private var entries: [TiNotificationEntry] = []
  private var observers: [NSObjectProtocol] = []
  private var disposing = false
  private let bottomLane = UIView()
  private let topBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
  private let bottomBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))

  static func forHost(_ host: UIView) -> TiNotificationOverlay {
    if let existing = hosts.object(forKey: host) { return existing }
    let overlay = TiNotificationOverlay(frame: host.bounds)
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    host.addSubview(overlay)
    overlay.layoutIfNeeded()
    hosts.setObject(overlay, forKey: host)
    return overlay
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    // UIKit tracks the current docked keyboard, including a keyboard that was
    // already visible before this overlay existed. The real bottom-card
    // container makes keyboard-guide changes participate in Auto Layout.
    bottomLane.translatesAutoresizingMaskIntoConstraints = false
    addSubview(bottomLane)
    keyboardLayoutGuide.followsUndockedKeyboard = false
    // Apply the host's current safe area ourselves. The guide can retain a
    // portrait safe-area placeholder after rotation when no keyboard is shown.
    if #available(iOS 17.0, *) { keyboardLayoutGuide.usesBottomSafeArea = false }
    NSLayoutConstraint.activate([
      bottomLane.topAnchor.constraint(equalTo: topAnchor),
      bottomLane.leadingAnchor.constraint(equalTo: leadingAnchor),
      bottomLane.trailingAnchor.constraint(equalTo: trailingAnchor),
      bottomLane.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor)
    ])
    for (blur, top) in [(topBlur, true), (bottomBlur, false)] {
      blur.isUserInteractionEnabled = false
      let mask = CAGradientLayer()
      mask.colors = top ? [UIColor.black.cgColor, UIColor.clear.cgColor]
        : [UIColor.clear.cgColor, UIColor.black.cgColor]
      blur.layer.mask = mask
      (top ? self : bottomLane).addSubview(blur)
    }
    observe(UIApplication.didEnterBackgroundNotification) { [weak self] _ in
      self?.dismissAll(reason: "background")
    }
    observe(UIScene.didEnterBackgroundNotification) { [weak self] note in
      guard let self, let scene = note.object as? UIWindowScene,
        scene === self.window?.windowScene else { return }
      self.dismissAll(reason: "background")
    }
    observe(UIScene.didDisconnectNotification) { [weak self] note in
      guard let self, let scene = note.object as? UIWindowScene,
        scene === self.window?.windowScene else { return }
      self.dismissAll(reason: "detached")
    }

  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  private func observe(_ name: Notification.Name, handler: @escaping (Notification) -> Void) {
    observers.append(NotificationCenter.default.addObserver(forName: name, object: nil,
      queue: .main, using: handler))
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let hit = super.hitTest(point, with: event)
    return hit === self || hit === bottomLane ? nil : hit
  }
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { dismissAll(reason: "windowClosed") }
  }
  override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); setNeedsLayout() }
  override func layoutSubviews() { super.layoutSubviews(); layoutStack() }

  func show(_ proxy: TiUINotificationProxy) {
    guard !disposing else { return }
    let entry = TiNotificationEntry(proxy)
    proxy.rememberSelf()
    proxy.presentationID = entry.id
    proxy.overlay = self
    let card = entry.card
    card.onClick = { [weak proxy, weak entry] in
      guard let entry else { return }
      guard let proxy, proxy.presentationID == entry.id else { return }
      proxy.fireEvent("click", with: ["id": entry.id, "notification": proxy])
      if TiUtils.boolValue(entry.options["dismissOnClick"], def: false) {
        proxy.overlay?.dismiss(proxy, reason: "click", animated: true)
      }
    }
    card.onDismiss = { [weak self, weak proxy] reason in
      if let proxy { self?.dismiss(proxy, reason: reason, animated: true) }
    }
    card.onSwipeBegan = { [weak self, weak card] in
      self?.entries.forEach { if $0.card !== card { $0.card.closeAction(animated: true) } }
    }
    let previous = entries.map { ($0.card, $0.card.center, $0.card.transform) }
    entries.append(entry)
    superview?.bringSubviewToFront(self)
    (entry.top ? self : bottomLane).addSubview(card)
    layoutIfNeeded()
    layoutStack()
    for (view, center, transform) in previous { view.center = center; view.transform = transform }
    let duration = min(3000, max(0, number(entry.options, "entranceDuration", 450))) / 1000
    card.prepareEntrance(scale: CGFloat(min(1, max(0.5, number(entry.options, "entranceScale", 0.9)))),
      duration: duration, fromTop: entry.top)
    animate { self.layoutStack() }
    card.startEntrance(duration: duration, bounce: CGFloat(min(1, max(0, number(entry.options, "entranceBounce", 0)))))
    // SDK duration is a category, never milliseconds. timeout is an explicit
    // iOS-only millisecond override; zero preserves TiToasts' persistent mode.
    let milliseconds = min(86400000, max(0, number(entry.options, "timeout",
      number(entry.options, "duration", 0) == 1 ? 3500 : 2000)))
    if milliseconds > 0 {
      let timer = DispatchWorkItem { [weak self, weak proxy, weak entry] in
        if let entry, let proxy, proxy.presentationID == entry.id { self?.dismiss(proxy, reason: "timeout", animated: true) }
      }
      entry.timer = timer
      DispatchQueue.main.asyncAfter(deadline: .now() + milliseconds / 1000, execute: timer)
    }
    UIAccessibility.post(notification: .announcement, argument: card.accessibilityLabel)
  }

  func updateLayout(_ proxy: TiUINotificationProxy, key: String, value: Any?) {
    guard let entry = entries.first(where: { $0.proxy === proxy && $0.reason == nil }) else { return }
    entry.options[key] = value is NSNull ? nil : value
    if key == "position" {
      entry.card.stopEntrance(at: .end)
      entry.card.closeAction(animated: false)
    } else if key == "glassTintOpacity" {
      entry.card.setGlassTintOpacity(CGFloat(min(1, max(0, number(entry.options, key, 0)))))
    }
    layoutStack()
  }

  func updateMessage(_ proxy: TiUINotificationProxy, value: String) {
    entries.first { $0.proxy === proxy && $0.reason == nil }?.card.updateMessage(value)
  }

  func dismiss(_ proxy: TiUINotificationProxy, reason: String, animated: Bool) {
    guard let entry = entries.first(where: { $0.proxy === proxy }), entry.reason == nil else { return }
    entry.reason = reason
    entry.timer?.cancel()
    entry.timer = nil
    entry.card.isUserInteractionEnabled = false
    entry.card.stopEntrance()
    let changes = {
      if !UIAccessibility.isReduceMotionEnabled {
        entry.card.center.x = -entry.card.bounds.width
        entry.card.transitionBlur.effect = UIBlurEffect(style: .regular)
      }
      entry.card.alpha = 0
      self.layoutStack()
    }
    if animated { animate(changes) { [weak self] in self?.finish(entry) } }
    else { finish(entry); layoutStack() }
  }

  private func dismissAll(reason: String) {
    guard !disposing else { return }
    disposing = true
    for entry in entries { entry.reason = entry.reason ?? reason; finish(entry) }
    disposing = false
  }

  private func finish(_ entry: TiNotificationEntry) {
    guard entries.contains(where: { $0 === entry }) else { return }
    entry.timer?.cancel()
    entry.card.stopEntrance()
    entry.card.layer.removeAllAnimations()
    entry.card.onClick = nil
    entry.card.onDismiss = nil
    entry.card.onSwipeBegan = nil
    entry.card.removeFromSuperview()
    entries.removeAll { $0 === entry }
    entry.proxy.completed(id: entry.id, reason: entry.reason ?? "programmatic")
    if entries.isEmpty {
      // Do not remove the overlay during reentrant completed -> show callbacks.
      Self.hosts.removeObject(forKey: superview ?? self)
      removeFromSuperview()
    }
  }

  private func layoutStack() {
    let all = entries.filter { $0.reason == nil }
    let safeBounds = bounds.inset(by: safeAreaInsets)
    let keyboardTop = min(bottomLane.frame.maxY, safeBounds.maxY)
    let keyboardVisible = bottomLane.frame.maxY < safeBounds.maxY - 0.5
    for top in [true, false] {
      let visible = all.filter { $0.top == top }
      let stackHeight = min(CGFloat(max(0, visible.count - 1)) * 12.5, 25)
      for (depth, entry) in visible.reversed().enumerated() {
        let parent: UIView = top ? self : bottomLane
        if entry.card.superview !== parent { parent.addSubview(entry.card) }
        let options = entry.options
        let width = min(CGFloat(max(180, number(options, "toastWidth", 310))), max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right - 40))
        let offsetY = CGFloat(number(options, "yOffset", 0) + number(options, "verticalMargin", 0) * Double(bounds.height))
        let bottomOffset = max(0, number(options, "bottomOffset", 0))
        // An omitted keyboardOffset preserves the previous bottomOffset behavior.
        let bottomGap = keyboardVisible
          ? max(0, number(options, "keyboardOffset", bottomOffset)) : bottomOffset
        let y = top
          ? bounds.minY + safeAreaInsets.top + CGFloat(max(0, number(options, "topOffset", 0))) + stackHeight + offsetY
          : keyboardTop - CGFloat(bottomGap) - 65 - stackHeight - offsetY
        let layer = CGFloat(min(depth, 2)), scale = 1 - layer * 0.05
        entry.card.bounds = CGRect(x: 0, y: 0, width: width, height: 65)
        let x = safeBounds.midX + CGFloat(number(options, "xOffset", 0) + number(options, "horizontalMargin", 0) * Double(bounds.width))
        let centerY = top ? y + 32.5 * scale - layer * 10 : y + 65 - 32.5 * scale + layer * 10
        let availableBottom = top ? bounds.maxY - safeAreaInsets.bottom : keyboardTop
        entry.card.center = CGPoint(x: min(bounds.maxX - safeAreaInsets.right - width / 2,
          max(bounds.minX + safeAreaInsets.left + width / 2, x)), y: min(max(bounds.minY + safeAreaInsets.top + 32.5, availableBottom - 32.5),
            max(bounds.minY + safeAreaInsets.top + 32.5, centerY)))
        entry.card.transform = CGAffineTransform(scaleX: scale, y: scale)
        entry.card.layer.zPosition = CGFloat(visible.count - depth)
        entry.card.isHidden = depth > 2
        entry.card.isUserInteractionEnabled = depth == 0
        entry.card.accessibilityElementsHidden = depth != 0
      }
      let blur = top ? topBlur : bottomBlur
      blur.frame = CGRect(x: 0, y: top ? 0 : keyboardTop - 90, width: bounds.width,
        height: top ? safeAreaInsets.top + 90 : bounds.maxY - keyboardTop + 90)
      blur.layer.mask?.frame = blur.bounds
      blur.alpha = visible.contains { TiUtils.boolValue($0.options["softBackground"], def: true) } ? 1 : 0
    }
  }

  private func animate(_ changes: @escaping () -> Void, completion: (() -> Void)? = nil) {
    UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3, delay: 0,
      options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction],
      animations: changes, completion: { _ in completion?() })
  }
}
