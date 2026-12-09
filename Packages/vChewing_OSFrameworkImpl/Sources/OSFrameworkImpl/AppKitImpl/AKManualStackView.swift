// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - AKManualStackView

/// 以 frame 排版之堆疊容器，取代 `NSStackView` 於小列（每列一顆標籤＋一顆控件）上之使用。
///
/// **事由**（P390）：10.9 之 `NSStackView` 由 `NSStackViewContainer` 與 `NSStackViewSpacer` 組成——
/// 每建一個堆疊就多出容器與間隔視圖，且每個子視圖各帶一串約束。設定窗每列本已嵌套兩三層堆疊，
/// 到了 10.9 便放大成三倍以上的視圖與約束：實測鍵盤設定頁 686 個子視圖、建置 493ms、
/// 版面 203ms。本型別以 frame 直接排版，不建容器、不建間隔視圖、不為子視圖加約束。
///
/// **範圍**：只用於「尺寸已知、內容靜態」之小列；分節、區塊框與面板仍沿用原有 DSL。
/// 需要 Auto Layout 之互動（例如隨視窗縮放）不由此型別承擔。
public final class AKManualStackView: NSView {
  // MARK: Lifecycle

  public init(
    _ orientation: NSUserInterfaceLayoutOrientation,
    spacing: CGFloat = 0,
    insets: NSEdgeInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
  ) {
    self.orientation = orientation
    self.spacing = spacing
    self.edgeInsets = insets
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  public required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Public

  public enum CrossAlignment {
    case leading
    case center
    case trailing
    case fill
  }

  override public var isFlipped: Bool { true }

  /// 內容所需尺寸：軸向為各子視圖之和（含間距與邊距），橫向取最大值。
  override public var intrinsicContentSize: NSSize {
    guard !arrangedSubviews.isEmpty else { return .zero }
    let sizes = arrangedSubviews.map { measure($0) }
    let insets = edgeInsets
    switch orientation {
    case .horizontal:
      let width = sizes.reduce(0) { $0 + $1.width }
        + spacing * CGFloat(max(arrangedSubviews.count - 1, 0)) + insets.left + insets.right
      let height = (sizes.map(\.height).max() ?? 0) + insets.top + insets.bottom
      return NSSize(width: width, height: height)
    case .vertical:
      let height = sizes.reduce(0) { $0 + $1.height }
        + spacing * CGFloat(max(arrangedSubviews.count - 1, 0)) + insets.top + insets.bottom
      let width = (sizes.map(\.width).max() ?? 0) + insets.left + insets.right
      return NSSize(width: width, height: height)
    @unknown default:
      return .zero
    }
  }

  public var orientation: NSUserInterfaceLayoutOrientation
  public var spacing: CGFloat
  public var edgeInsets: NSEdgeInsets
  public var crossAlignment: CrossAlignment = .leading

  /// 已加入之項目；`flexible` 者吸收軸向剩餘空間（例如列中的彈性空白）。
  public private(set) var arrangedSubviews: [NSView] = []

  override public func layout() {
    super.layout()
    guard !arrangedSubviews.isEmpty else { return }
    let content = NSRect(
      x: edgeInsets.left,
      y: edgeInsets.top,
      width: max(bounds.width - edgeInsets.left - edgeInsets.right, 0),
      height: max(bounds.height - edgeInsets.top - edgeInsets.bottom, 0)
    )
    var sizes = arrangedSubviews.map { measure($0) }
    let totalSpacing = spacing * CGFloat(max(arrangedSubviews.count - 1, 0))

    switch orientation {
    case .horizontal:
      let fixed = sizes.reduce(0) { $0 + $1.width } + totalSpacing
      let flexibleCount = flexibleFlags.filter { $0 }.count
      if flexibleCount > 0, content.width > fixed {
        let extra = (content.width - fixed) / CGFloat(flexibleCount)
        for index in arrangedSubviews.indices where flexibleFlags[index] {
          sizes[index].width += extra
        }
      }
      var x = content.minX
      for (index, view) in arrangedSubviews.enumerated() {
        let size = sizes[index]
        let y: CGFloat
        switch crossAlignment {
        case .leading: y = content.minY
        case .center: y = content.minY + (content.height - size.height) / 2
        case .trailing: y = content.maxY - size.height
        case .fill: y = content.minY
        }
        let height = crossAlignment == .fill ? content.height : size.height
        view.frame = NSRect(x: x, y: y, width: size.width, height: height)
        x += size.width + spacing
      }
    case .vertical:
      var y = content.minY
      for (index, view) in arrangedSubviews.enumerated() {
        let size = sizes[index]
        let x: CGFloat
        switch crossAlignment {
        case .leading: x = content.minX
        case .center: x = content.minX + (content.width - size.width) / 2
        case .trailing: x = content.maxX - size.width
        case .fill: x = content.minX
        }
        let width = crossAlignment == .fill ? content.width : size.width
        view.frame = NSRect(x: x, y: y, width: width, height: size.height)
        y += size.height + spacing
      }
    @unknown default:
      break
    }
  }

  public func addArrangedSubview(
    _ view: NSView,
    size: NSSize? = nil,
    flexible: Bool = false
  ) {
    view.translatesAutoresizingMaskIntoConstraints = true
    view.autoresizingMask = []
    arrangedSubviews.append(view)
    explicitSizes.append(size)
    flexibleFlags.append(flexible)
    addSubview(view)
    invalidateIntrinsicContentSize()
    needsLayout = true
  }

  public func removeAllArrangedSubviews() {
    arrangedSubviews.forEach { $0.removeFromSuperview() }
    arrangedSubviews.removeAll()
    flexibleFlags.removeAll()
    explicitSizes.removeAll()
    invalidateIntrinsicContentSize()
  }

  // MARK: Private

  private var flexibleFlags: [Bool] = []

  private var explicitSizes: [NSSize?] = []

  /// 子視圖之實需尺寸：先取呼叫端指定者，再取 `fittingSize`，最後以子視圖自身之 `==` 寬高約束覆寫。
  private func measure(_ view: NSView) -> NSSize {
    let index = arrangedSubviews.firstIndex(where: { $0 === view })
    if let index, let explicit = explicitSizes[index] { return explicit }
    var size = view.fittingSize
    for constraint in view.constraints
      where constraint.firstItem as? NSView === view
      && constraint.secondItem == nil
      && constraint.relation == .equal {
      switch constraint.firstAttribute {
      case .width: size.width = constraint.constant
      case .height: size.height = constraint.constant
      default: break
      }
    }
    return size
  }
}
