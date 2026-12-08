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

// UIKit rendering adapted from TiToasts (MIT), Copyright (c) 2026 DesignByMind LLC.
// See maintainer-docs/ios-notification.md for attribution and the retained license.
import TitaniumKit
import UIKit

/// Nil leaves the existing text-style/button configuration unchanged.
private func notificationSymbolWeight(_ value: Any?) -> UIImage.SymbolWeight? {
  switch (TiUtils.stringValue(value) ?? "").lowercased() {
  case "ultralight": return .ultraLight
  case "thin": return .thin
  case "light": return .light
  case "regular": return .regular
  case "medium": return .medium
  case "semibold": return .semibold
  case "bold": return .bold
  case "heavy": return .heavy
  case "black": return .black
  default: return nil
  }
}

private final class ToastBody: UIView {
  var onActivate: (() -> Void)?
  override func accessibilityActivate() -> Bool {
    onActivate?()
    return true
  }
}

/// UIKit capsule with native glass and a custom iOS 26-compatible swipe action.
final class TiNotificationCard: UIView, UIGestureRecognizerDelegate {
  let transitionBlur = UIVisualEffectView(effect: nil)
  var onClick: (() -> Void)?
  var onDismiss: ((String) -> Void)?
  var onSwipeBegan: (() -> Void)?
  private let motion = UIView()
  private var entranceAnimator: UIViewPropertyAnimator?
  private let capsule = ToastBody()
  private let glass = UIVisualEffectView()
  private let gradient = CAGradientLayer()
  private let symbol = UIImageView()
  private let titleLabel = UILabel()
  private let messageLabel = UILabel()
  private let action = UIButton(type: .system)
  private let actionRevealDistance: CGFloat = 72
  private let actionRevealStart: CGFloat = 48
  private let actionMinimumGap: CGFloat = 12
  private var opacity: CGFloat
  private var offset: CGFloat = 0
  private var initialOffset: CGFloat = 0
  private var recognitionTranslation: CGFloat = 0
  private var offsetBeforePan: CGFloat = 0
  private var tint: UIColor
  private var pan: UIPanGestureRecognizer!

  init(options: [String: Any], opacity: CGFloat) {
    self.opacity = opacity
    tint = TiUtils.colorValue(options["tintColor"])?.color ?? .systemGreen
    super.init(frame: .zero)
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.06
    layer.shadowRadius = 5
    layer.shadowOffset = CGSize(width: 0, height: 10)
    action.backgroundColor = TiUtils.colorValue(options["actionBackgroundColor"])?.color ?? .systemRed
    action.tintColor = TiUtils.colorValue(options["actionSymbolColor"])?.color ?? .white
    let actionSymbol = TiUtils.stringValue(options["actionSymbol"]) ?? "checkmark"
    let actionImage = UIImage(systemName: actionSymbol) ?? UIImage(systemName: "checkmark")
    action.setImage(actionImage?.withRenderingMode(.alwaysTemplate), for: .normal)
    if let weight = notificationSymbolWeight(options["actionSymbolWeight"]) {
      let weightConfiguration = UIImage.SymbolConfiguration(weight: weight)
      let configuration = action.currentPreferredSymbolConfiguration?.applying(weightConfiguration) ?? weightConfiguration
      action.setPreferredSymbolConfiguration(configuration, forImageIn: .normal)
    }
    action.accessibilityLabel = "Dismiss notification"
    action.addTarget(self, action: #selector(completeAction), for: .touchUpInside)
    action.alpha = 0
    addSubview(motion)
    motion.addSubview(capsule)
    motion.addSubview(action)
    capsule.layer.addSublayer(gradient)
    capsule.addSubview(glass)
    capsule.clipsToBounds = true
    glass.isUserInteractionEnabled = false
    symbol.image = UIImage(systemName: TiUtils.stringValue(options["symbol"]) ?? "checkmark.circle.fill")
    let symbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title1)
    if let weight = notificationSymbolWeight(options["symbolWeight"]) {
      symbol.preferredSymbolConfiguration = symbolConfiguration.applying(UIImage.SymbolConfiguration(weight: weight))
    } else {
      symbol.preferredSymbolConfiguration = symbolConfiguration
    }
    symbol.tintColor = tint
    symbol.contentMode = .scaleAspectFit
    symbol.isUserInteractionEnabled = false
    titleLabel.text = TiUtils.stringValue(options["title"]) ?? ""
    titleLabel.font = .preferredFont(forTextStyle: .callout)
    titleLabel.textColor = .label
    messageLabel.text = TiUtils.stringValue(options["message"]) ?? ""
    messageLabel.font = .preferredFont(forTextStyle: .caption2)
    messageLabel.textColor = .secondaryLabel
    for label in [titleLabel, messageLabel] {
      label.numberOfLines = 1
      label.lineBreakMode = .byTruncatingTail
      label.adjustsFontForContentSizeCategory = true
      capsule.addSubview(label)
    }
    capsule.addSubview(symbol)
    transitionBlur.isUserInteractionEnabled = false
    capsule.addSubview(transitionBlur)
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    capsule.addGestureRecognizer(tap)
    pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    pan.delegate = self
    addGestureRecognizer(pan)
    tap.require(toFail: pan)
    capsule.onActivate = { [weak self] in self?.tapped() }
    capsule.isAccessibilityElement = true
    capsule.accessibilityTraits = .button
    capsule.accessibilityLabel = [titleLabel.text, messageLabel.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    capsule.accessibilityHint = "Double tap to activate. Use the Dismiss action to remove."
    capsule.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Dismiss", target: self, selector: #selector(accessibilityDismiss))]
    if #available(iOS 17.0, *) {
      registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TiNotificationCard, _: UITraitCollection) in
        view.updateGlass()
      }
    }
    updateGlass()
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var accessibilityLabel: String? {
    get { capsule.accessibilityLabel }
    set { capsule.accessibilityLabel = newValue }
  }

  func updateMessage(_ value: String) {
    messageLabel.text = value
    capsule.accessibilityLabel = [titleLabel.text, value].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    setNeedsLayout()
  }

  func setGlassTintOpacity(_ value: CGFloat) { opacity = value; updateGlass() }

  private func updateGlass() {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      let effect = UIGlassEffect(style: .regular)
      effect.tintColor = (traitCollection.userInterfaceStyle == .dark ? UIColor.black : .white).withAlphaComponent(opacity)
      glass.effect = effect
    } else {
      glass.effect = UIBlurEffect(style: .systemUltraThinMaterial)
    }
    #else
    glass.effect = UIBlurEffect(style: .systemUltraThinMaterial)
    #endif
    gradient.colors = [tint.withAlphaComponent(0.15).cgColor, tint.withAlphaComponent(0.1).cgColor, UIColor.clear.cgColor]
    gradient.locations = [0, 0.5, 1]
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if #unavailable(iOS 17.0) { updateGlass() }
  }

  /// Entrance uses its own container so the stack's depth scale stays intact.
  func prepareEntrance(scale: CGFloat, duration: TimeInterval, fromTop: Bool) {
    layoutIfNeeded()
    guard duration > 0, !UIAccessibility.isReduceMotionEnabled else { return }
    motion.transform = CGAffineTransform(translationX: 0, y: fromTop ? -100 : 100).scaledBy(x: scale, y: scale)
    motion.alpha = 0
    transitionBlur.effect = UIBlurEffect(style: .regular)
  }

  func startEntrance(duration: TimeInterval, bounce: CGFloat) {
    guard duration > 0, !UIAccessibility.isReduceMotionEnabled else { return }
    // Critical damping gives a fast arrival with a slow, non-overshooting tail.
    // Reducing damping adds a small overshoot when bounce is requested.
    let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 1 - bounce * 0.3)
    entranceAnimator = animator
    animator.addAnimations { [weak self] in
      self?.motion.transform = .identity
      self?.motion.alpha = 1
      self?.transitionBlur.effect = nil
    }
    animator.startAnimation()
  }

  /// Freeze an interrupted entrance before dismissal; never snap to its endpoint.
  func stopEntrance(at position: UIViewAnimatingPosition = .current) {
    if let animator = entranceAnimator, animator.state == .active {
      animator.stopAnimation(false)
      animator.finishAnimation(at: position)
    }
    entranceAnimator = nil
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    motion.bounds = bounds
    motion.center = CGPoint(x: bounds.midX, y: bounds.midY)
    layoutSwipe()
  }

  private func layoutSwipe() {
    capsule.frame = bounds.offsetBy(dx: offset, dy: 0)
    capsule.layer.cornerRadius = bounds.height / 2
    glass.frame = capsule.bounds
    glass.layer.cornerRadius = bounds.height / 2
    glass.clipsToBounds = true
    gradient.frame = capsule.bounds
    transitionBlur.frame = capsule.bounds
    let iconWidth: CGFloat = 30
    symbol.frame = CGRect(x: 20, y: (bounds.height - 34) / 2, width: iconWidth, height: 34)
    let x: CGFloat = 20 + iconWidth + 15
    let textWidth = max(0, bounds.width - x - 20)
    let hasTitle = !(titleLabel.text ?? "").isEmpty
    messageLabel.font = .preferredFont(forTextStyle: hasTitle ? .caption2 : .callout)
    messageLabel.textColor = hasTitle ? .secondaryLabel : .label
    let titleHeight = hasTitle ? min(26, titleLabel.font.lineHeight) : 0
    let messageHeight = min(26, messageLabel.font.lineHeight)
    let gap: CGFloat = hasTitle ? 4 : 0
    let total = titleHeight + messageHeight + gap
    titleLabel.frame = CGRect(x: x, y: (bounds.height - total) / 2, width: textWidth, height: titleHeight)
    messageLabel.frame = CGRect(x: x, y: titleLabel.frame.maxY + gap, width: textWidth, height: messageHeight)
    // Reveal a complete circle with uniform scale (including its checkmark).
    // Its width only grows beyond the settled reveal, during a full swipe.
    let distance = max(0, -offset)
    let progress = min(1, max(0, (distance - actionRevealStart) / (actionRevealDistance - actionRevealStart)))
    let eased = progress * progress * (3 - 2 * progress)
    let diameter: CGFloat = 52
    let actionWidth = max(diameter, distance - (actionRevealDistance - diameter))
    action.bounds = CGRect(x: 0, y: 0, width: actionWidth, height: diameter)
    action.layer.cornerRadius = diameter / 2
    let scale = UIAccessibility.isReduceMotionEnabled ? 1 : max(0.001, eased)
    let restingCenter = bounds.width - 8 - actionWidth / 2
    // Keep even the invisible starting position clear of the capsule. UIKit
    // interpolates this position during settle animations, so fading in or
    // closing cannot carry the circle through the glass edge.
    let separatedCenter = capsule.frame.maxX + actionMinimumGap + actionWidth * scale / 2
    action.center = CGPoint(x: max(restingCenter, separatedCenter), y: bounds.midY)
    action.transform = CGAffineTransform(scaleX: scale, y: scale)
    action.alpha = eased
    action.isUserInteractionEnabled = progress >= 0.8
    action.accessibilityElementsHidden = progress < 0.8
  }

  func closeAction(animated: Bool) { settle(to: 0, animated: animated) }
  private func settle(to value: CGFloat, animated: Bool = true) {
    offset = value
    UIView.animate(withDuration: animated && !UIAccessibility.isReduceMotionEnabled ? 0.3 : 0,
      delay: 0, options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
      self.layoutSwipe()
    }
  }

  @objc private func tapped() {
    if offset < -1 { closeAction(animated: true) } else { onClick?() }
  }
  @objc private func completeAction() { onDismiss?("action") }
  @objc private func accessibilityDismiss() -> Bool { onDismiss?("action"); return true }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return true }
    let velocity = recognizer.velocity(in: self)
    let horizontal = abs(velocity.x) > abs(velocity.y) && (velocity.x < 0 || offset < 0)
    // UIPan resets its translation when it recognizes. Preserve the movement
    // that crossed its threshold, including very fast begin/end-only swipes.
    if horizontal { recognitionTranslation = recognizer.translation(in: self).x }
    return horizontal
  }

  @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
    switch recognizer.state {
    case .began:
      offsetBeforePan = offset
      initialOffset = offset + recognitionTranslation
      offset = min(0, max(-bounds.width, initialOffset))
      onSwipeBegan?()
      layoutSwipe()
    case .changed:
      offset = min(0, max(-bounds.width, initialOffset + recognizer.translation(in: self).x))
      layoutSwipe()
    case .ended:
      offset = min(0, max(-bounds.width, initialOffset + recognizer.translation(in: self).x))
      let velocity = recognizer.velocity(in: self).x
      if -offset > bounds.width * 0.65 || (velocity < -850 && -offset > bounds.width * 0.45) {
        onDismiss?("swipe")
      } else {
        settle(to: -offset > 38 && velocity < 250 ? -actionRevealDistance : 0)
      }
    case .cancelled, .failed: settle(to: offsetBeforePan)
    default: break
    }
  }
}
