import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Keeps the native Liquid Glass tab bar bridge alive for the app's lifetime.
  private var nativeGlass: AthenaNativeGlassBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Native Apple Liquid Glass tab bar. On iOS 26+ the Flutter side embeds
    // the UIKit bar built from UIGlassEffect; everywhere else (and whenever
    // Liquid Glass is switched off in Settings) it keeps its own shader bar.
    let bridge = AthenaNativeGlassBridge(messenger: engineBridge.applicationRegistrar.messenger())
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AthenaNativeGlass") {
      bridge.register(with: registrar)
    }
    nativeGlass = bridge
  }
}

// MARK: - Dart bridge

/// Connects the Dart side ("athena/native_glass") with the platform view
/// factory ("athena/glass_tab_bar").
///
/// `supported` answers whether this device can draw the native bar (iOS 26+
/// built with the iOS 26 SDK). `update` forwards selection / theme changes to
/// the live bar. The bar reports taps and drags back through `onSelect`.
final class AthenaNativeGlassBridge {
  static let viewType = "athena/glass_tab_bar"
  static let channelName = "athena/native_glass"

  private let channel: FlutterMethodChannel
  private var views: [Int64: WeakView] = [:]

  private struct WeakView {
    weak var value: NativeGlassPlatformView?
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: AthenaNativeGlassBridge.channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(GlassTabBarFactory(bridge: self), withId: AthenaNativeGlassBridge.viewType)
  }

  func adopt(_ view: NativeGlassPlatformView) {
    views = views.filter { $0.value.value != nil }
    views[view.viewId] = WeakView(value: view)
    view.onSelect = { [weak self, weak view] id in
      guard let view = view else { return }
      self?.sendSelect(id: id, from: view.viewId)
    }
  }

  private func sendSelect(id: String, from viewId: Int64) {
    channel.invokeMethod("onSelect", arguments: ["id": id, "viewId": viewId] as [String: Any])
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "supported":
      result(GlassTabBar.isSupported)
    case "update":
      guard
        let args = call.arguments as? [String: Any],
        let number = args["viewId"] as? NSNumber,
        let view = views[number.int64Value]?.value
      else {
        result(nil)
        return
      }
      view.apply(args)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

final class GlassTabBarFactory: NSObject, FlutterPlatformViewFactory {
  private weak var bridge: AthenaNativeGlassBridge?

  init(bridge: AthenaNativeGlassBridge) {
    self.bridge = bridge
    super.init()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    let view = NativeGlassPlatformView(viewId: viewId, frame: frame)
    if let bridge = bridge {
      bridge.adopt(view)
    }
    if let args = args as? [String: Any] {
      view.apply(args)
    }
    return view
  }

  /// Creation parameters arrive from Dart as a standard message-codec map.
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    return FlutterStandardMessageCodec.sharedInstance()
  }
}

/// Thin FlutterPlatformView adapter around `GlassTabBar`.
final class NativeGlassPlatformView: NSObject, FlutterPlatformView {
  let viewId: Int64
  var onSelect: ((String) -> Void)?

  private let bar: GlassTabBar

  init(viewId: Int64, frame: CGRect) {
    self.viewId = viewId
    self.bar = GlassTabBar(frame: frame)
    super.init()
    bar.onSelect = { [weak self] id in
      self?.onSelect?(id)
    }
  }

  func view() -> UIView {
    return bar
  }

  func apply(_ args: [String: Any]) {
    bar.apply(args)
  }
}

// MARK: - The bar

/// The floating Liquid Glass tab bar: a capsule of regular glass with a
/// faint neutral shade (a little dimmer than before, still clear) that
/// refracts whatever the Flutter content underneath draws, and a clearer
/// selector pill made of clear glass resting on top of it. The pill can be
/// dragged across the tabs - stretching like a drop of liquid as it speeds up
/// - and springs back to the nearest slot on release. Tapping a tab selects
/// it directly.
final class GlassTabBar: UIView {
  struct TabItem {
    let id: String
    let label: String
  }

  /// True only when the app is built with Xcode 26+ (iOS 26 SDK) and runs on
  /// iOS 26 or newer.
  static var isSupported: Bool {
#if compiler(>=6.2)
    if #available(iOS 26.0, *) { return true }
#endif
    return false
  }

  var onSelect: ((String) -> Void)?

  private let pillInset: CGFloat = 5
  private let liftScale: CGFloat = 1.12

  private var tabs: [TabItem] = []
  private var cells: [TabCell] = []
  private var selectedIndex = 0

  private var textColor: UIColor = .label
  private var subtextColor: UIColor = .secondaryLabel
  private var isDark = true
  private var pureBlack = false

  // iOS 26 glass layers. Bottom to top: bar glass, the faint shade that
  // dims the bar, the clearer pill glass, then the cells.
  private var barGlass: UIView?
  private var barShade: UIView?
  private var pillGlass: UIView?
  // Pre-iOS 26 stand-ins, so the view is never invisible if it is created there.
  private var legacyBackdrop: UIVisualEffectView?
  private var legacyPill: UIView?

  private var isDragging = false
  private var dragCenterX: CGFloat = 0
  /// 0..1 stretch while dragging: the pill elongates along the bar and thins
  /// slightly as the finger speeds up, then relaxes when it slows or lands.
  private var dragStretch: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    clipsToBounds = false
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.40
    layer.shadowRadius = 22
    layer.shadowOffset = CGSize(width: 0, height: 10)
    buildBackdrop()

    let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.cancelsTouchesInView = true
    addGestureRecognizer(pan)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var pillView: UIView? {
    return pillGlass ?? legacyPill
  }

  // MARK: Backdrop layers

  private func buildBackdrop() {
#if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      // The bar is regular glass with a faint neutral shade over it: a
      // little dimmer than clear glass, still clear enough to see through.
      let bar = makeGlassView(style: .regular, interactive: false)
      addSubview(bar)
      barGlass = bar

      let shade = UIView()
      shade.isUserInteractionEnabled = false
      shade.clipsToBounds = true
      shade.layer.cornerCurve = .continuous
      addSubview(shade)
      barShade = shade

      // The pill on top stays clear glass, so it reads as the brighter,
      // clearer drop of liquid resting on the shaded bar.
      let pill = makeGlassView(style: .clear, interactive: false)
      addSubview(pill)
      pillGlass = pill
      updateBarShade()
      return
    }
#endif
    let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    backdrop.isUserInteractionEnabled = false
    backdrop.clipsToBounds = true
    addSubview(backdrop)
    legacyBackdrop = backdrop

    let pill = UIView()
    pill.isUserInteractionEnabled = false
    pill.backgroundColor = UIColor.white.withAlphaComponent(0.16)
    pill.layer.borderWidth = 1
    pill.layer.borderColor = UIColor.white.withAlphaComponent(0.30).cgColor
    addSubview(pill)
    legacyPill = pill
  }

#if compiler(>=6.2)
  @available(iOS 26.0, *)
  private func makeGlassView(style: UIGlassEffect.Style, interactive: Bool) -> UIVisualEffectView {
    let effect = UIGlassEffect(style: style)
    effect.isInteractive = interactive
    let view = UIVisualEffectView(effect: effect)
    // Liquid Glass ignores layer corner radii and masks; the corner
    // configuration is what shapes it.
    view.cornerConfiguration = .capsule()
    view.isUserInteractionEnabled = false
    view.backgroundColor = .clear
    return view
  }
#endif

  /// Faint neutral shade over the bar glass so the capsule sits a little
  /// dimmer than the clear pill resting on it. It never covers the pill.
  private func updateBarShade() {
    guard let shade = barShade else { return }
    let alpha: CGFloat
    if isDark {
      alpha = pureBlack ? 0.18 : 0.12
    } else {
      alpha = 0.04
    }
    shade.backgroundColor = UIColor.black.withAlphaComponent(alpha)
  }

  // MARK: Data from Dart

  /// Applies a creation / update payload:
  /// `{tabs: [{id, label}], selected, textColor, subtextColor, dark, pureBlack}`
  /// where the colours are ARGB integers.
  func apply(_ args: [String: Any]) {
    if let rawTabs = args["tabs"] as? [[String: Any]] {
      let items: [TabItem] = rawTabs.compactMap { entry in
        guard let id = entry["id"] as? String, let label = entry["label"] as? String else { return nil }
        return TabItem(id: id, label: label)
      }
      var same = items.count == tabs.count
      if same {
        for (index, item) in items.enumerated() where item.id != tabs[index].id || item.label != tabs[index].label {
          same = false
          break
        }
      }
      if !same {
        tabs = items
        rebuildCells()
      }
    }

    if let number = args["textColor"] as? NSNumber { textColor = UIColor(argb: number.uint32Value) }
    if let number = args["subtextColor"] as? NSNumber { subtextColor = UIColor(argb: number.uint32Value) }
    if let value = args["pureBlack"] as? Bool { pureBlack = value }
    if let value = args["dark"] as? Bool {
      isDark = value
      overrideUserInterfaceStyle = value ? .dark : .light
      layer.shadowOpacity = value ? (pureBlack ? 0.55 : 0.40) : 0.12
    }
    updateBarShade()

    let target: Int
    if let id = args["selected"] as? String, let index = tabs.firstIndex(where: { $0.id == id }) {
      target = index
    } else {
      target = min(max(selectedIndex, 0), max(tabs.count - 1, 0))
    }
    let selectionChanged = target != selectedIndex
    selectedIndex = target
    refreshCells(animated: selectionChanged)
    if !isDragging {
      movePillToSlot(animated: selectionChanged && window != nil)
    }
    setNeedsLayout()
  }

  // MARK: Cells

  private func rebuildCells() {
    for cell in cells {
      cell.removeFromSuperview()
    }
    cells = []
    for item in tabs {
      let cell = TabCell(item: item)
      cell.addTarget(self, action: #selector(cellTapped(_:)), for: .touchUpInside)
      // Added after the glass views, so the glyphs and labels always sit on
      // top of the glass instead of being warped by it.
      addSubview(cell)
      cells.append(cell)
    }
  }

  /// Refreshes every tab's look. When the selection changes while the bar
  /// is on screen, the new active / inactive colours and glyphs cross-fade
  /// instead of flipping abruptly, which keeps the drag feeling fluid.
  private func refreshCells(animated: Bool = true) {
    for (index, cell) in cells.enumerated() where index < tabs.count {
      let update = {
        cell.configure(
          item: self.tabs[index],
          selected: index == self.selectedIndex,
          textColor: self.textColor,
          subtextColor: self.subtextColor
        )
      }
      if animated && window != nil {
        UIView.transition(
          with: cell,
          duration: 0.18,
          options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
          animations: update,
          completion: nil
        )
      } else {
        update()
      }
    }
  }

  // MARK: Layout

  override func layoutSubviews() {
    super.layoutSubviews()
    let bounds = self.bounds
    guard bounds.width > 0, bounds.height > 0 else { return }

    barGlass?.frame = bounds
    if let shade = barShade {
      shade.frame = bounds
      shade.layer.cornerRadius = bounds.height / 2
    }
    if let backdrop = legacyBackdrop {
      backdrop.frame = bounds
      backdrop.layer.cornerRadius = bounds.height / 2
    }
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    legacyPill?.layer.cornerRadius = max(0, bounds.height / 2 - pillInset)

    let count = cells.count
    if count > 0 {
      let cellWidth = bounds.width / CGFloat(count)
      for (index, cell) in cells.enumerated() {
        cell.frame = CGRect(x: CGFloat(index) * cellWidth, y: 0, width: cellWidth, height: bounds.height)
      }
    }

    if let pill = pillView {
      pill.isHidden = count == 0
      if count > 0 {
        pill.frame = isDragging
          ? pillFrame(centerX: dragCenterX, lifted: true, stretch: dragStretch)
          : pillFrame(centerX: slotCenter(selectedIndex), lifted: false, stretch: 0)
      }
    }
  }

  private func slotCenter(_ index: Int) -> CGFloat {
    let count = max(cells.count, 1)
    return (CGFloat(index) + 0.5) * (bounds.width / CGFloat(count))
  }

  /// The pill's frame for a given centre. While lifted it swells by
  /// liftScale around that centre, like the Flutter bar's AnimatedScale;
  /// stretch (0..1) additionally pulls it wider along the bar and makes it
  /// a touch thinner, so fast drags look like liquid being pulled sideways.
  private func pillFrame(centerX: CGFloat, lifted: Bool, stretch: CGFloat = 0) -> CGRect {
    let count = max(cells.count, 1)
    let cellWidth = bounds.width / CGFloat(count)
    let baseWidth = max(0, cellWidth - pillInset * 2)
    let baseHeight = max(0, bounds.height - pillInset * 2)
    let s = lifted ? max(0, min(stretch, 1)) : 0
    let widthScale: CGFloat = lifted ? liftScale + 0.22 * s : 1
    let heightScale: CGFloat = lifted ? liftScale - 0.10 * s : 1
    let width = baseWidth * widthScale
    let height = baseHeight * heightScale
    let low = pillInset + width / 2
    let high = bounds.width - pillInset - width / 2
    let minX = min(low, high)
    let maxX = max(low, high)
    let cx = min(max(centerX, minX), maxX)
    return CGRect(x: cx - width / 2, y: bounds.midY - height / 2, width: width, height: height)
  }

  /// Springs the pill to the selected slot. The spring is under-damped so
  /// the pill overshoots slightly and wobbles into place like a drop of
  /// liquid, and velocity (the finger's horizontal speed in points per
  /// second) throws it towards the destination so a fast flick carries
  /// through instead of stopping at the slot.
  private func movePillToSlot(animated: Bool, velocity: CGFloat = 0) {
    guard let pill = pillView else { return }
    guard bounds.width > 0, bounds.height > 0, !cells.isEmpty else {
      setNeedsLayout()
      return
    }
    let target = pillFrame(centerX: slotCenter(selectedIndex), lifted: false, stretch: 0)
    if animated {
      let travel = target.midX - pill.frame.midX
      let kick: CGFloat = abs(travel) > 1 ? max(-2.6, min(2.6, velocity / travel)) : 0
      UIView.animate(
        withDuration: 0.5,
        delay: 0,
        usingSpringWithDamping: 0.68,
        initialSpringVelocity: kick,
        options: [.beginFromCurrentState, .allowUserInteraction]
      ) {
        pill.frame = target
      }
    } else {
      pill.frame = target
    }
  }

  // MARK: Selection and dragging

  @objc private func cellTapped(_ sender: TabCell) {
    guard let index = cells.firstIndex(of: sender) else { return }
    selectFromUser(index)
  }

  private func selectFromUser(_ index: Int) {
    guard index >= 0, index < tabs.count else { return }
    let changed = index != selectedIndex
    selectedIndex = index
    refreshCells()
    movePillToSlot(animated: true)
    if changed {
      onSelect?(tabs[index].id)
    }
  }

  /// Live selection while dragging: the tab under the pill's centre becomes
  /// selected as soon as the pill crosses into its slot.
  private func updateSelection(forCenterX x: CGFloat) {
    let count = cells.count
    guard count > 0, bounds.width > 0 else { return }
    let cellWidth = bounds.width / CGFloat(count)
    let index = min(max(Int(floor(x / cellWidth)), 0), count - 1)
    guard index != selectedIndex else { return }
    selectedIndex = index
    refreshCells()
    if index < tabs.count {
      onSelect?(tabs[index].id)
    }
  }

  @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
    guard !tabs.isEmpty, bounds.width > 0, let pill = pillView else { return }
    let x = gesture.location(in: self).x
    switch gesture.state {
    case .began:
      // The pill jumps under the finger and swells; from here it tracks the
      // finger one-to-one and stretches with the drag speed.
      isDragging = true
      dragCenterX = x
      dragStretch = 0
      pill.frame = pillFrame(centerX: x, lifted: true, stretch: 0)
      updateSelection(forCenterX: x)
    case .changed:
      dragCenterX = x
      // Ease the stretch towards the current speed so the shape flows
      // smoothly instead of snapping with every touch event.
      let targetStretch = min(abs(gesture.velocity(in: self).x) / 1700, 1)
      dragStretch += (targetStretch - dragStretch) * 0.45
      pill.frame = pillFrame(centerX: x, lifted: true, stretch: dragStretch)
      updateSelection(forCenterX: x)
    case .ended, .cancelled, .failed:
      let flick = gesture.velocity(in: self).x
      isDragging = false
      dragStretch = 0
      movePillToSlot(animated: true, velocity: flick)
    default:
      break
    }
  }
}

// MARK: - One tab

final class TabCell: UIControl {
  private let iconView = UIImageView()
  private let label = UILabel()
  private var item: GlassTabBar.TabItem
  private var isChosen = false
  private var textColor: UIColor = .label
  private var subtextColor: UIColor = .secondaryLabel

  init(item: GlassTabBar.TabItem) {
    self.item = item
    super.init(frame: .zero)
    backgroundColor = .clear
    isAccessibilityElement = true
    accessibilityTraits = .button

    iconView.contentMode = .scaleAspectFit
    iconView.isUserInteractionEnabled = false
    addSubview(iconView)

    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.75
    label.isUserInteractionEnabled = false
    addSubview(label)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(item: GlassTabBar.TabItem, selected: Bool, textColor: UIColor, subtextColor: UIColor) {
    self.item = item
    self.isChosen = selected
    self.textColor = textColor
    self.subtextColor = subtextColor
    applyLook()
  }

  private func applyLook() {
    let color = isChosen ? textColor : subtextColor
    let weight: UIImage.SymbolWeight = isChosen ? .semibold : .medium
    let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: weight)
    let name = TabCell.symbolName(for: item.id, selected: isChosen)
    iconView.image = UIImage(systemName: name, withConfiguration: configuration)
      ?? UIImage(systemName: "circle", withConfiguration: configuration)
    iconView.tintColor = color

    label.text = item.label
    label.textColor = color
    label.font = UIFont.systemFont(ofSize: 10.5, weight: isChosen ? .bold : .medium)

    accessibilityLabel = "\(item.label) tab"
    accessibilityTraits = isChosen ? [.button, .selected] : [.button]
  }

  private static func symbolName(for id: String, selected: Bool) -> String {
    switch id {
    case "home":
      return "sparkles"
    case "library":
      return selected ? "books.vertical.fill" : "books.vertical"
    case "web":
      return "globe"
    case "atsu":
      return selected ? "book.fill" : "book"
    case "settings":
      return "slider.horizontal.3"
    default:
      return "circle"
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let width = bounds.width
    let height = bounds.height
    guard width > 0, height > 0 else { return }
    let iconSide: CGFloat = 22
    let labelHeight: CGFloat = 13
    let gap: CGFloat = 2
    let total = iconSide + gap + labelHeight
    let top = max(0, floor((height - total) / 2))
    iconView.frame = CGRect(x: 0, y: top, width: width, height: iconSide)
    label.frame = CGRect(x: 0, y: top + iconSide + gap, width: width, height: labelHeight)
  }

  override var isHighlighted: Bool {
    didSet {
      guard oldValue != isHighlighted else { return }
      UIView.animate(withDuration: 0.12) {
        self.alpha = self.isHighlighted ? 0.55 : 1.0
      }
    }
  }

  override func accessibilityActivate() -> Bool {
    sendActions(for: .touchUpInside)
    return true
  }
}

// MARK: - Helpers

extension UIColor {
  /// Builds a colour from a 0xAARRGGBB integer, the format Dart's
  /// `Color.toARGB32()` produces.
  convenience init(argb: UInt32) {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    self.init(red: r, green: g, blue: b, alpha: a)
  }
}
