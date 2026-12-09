// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import OSFrameworkImplViaObjC
import SwiftExtension

#if canImport(AppKit)

  import AppKit
  @_exported import AppKitCrafted

  // MARK: - NSAlert

  extension NSAlert {
    public func beginSheetModal(
      at window: NSWindow?,
      completionHandler handler: ((NSApplication.ModalResponse) -> ())? = nil
    ) {
      if let window = window ?? NSApp.keyWindow {
        beginSheetModal(for: window, completionHandler: handler)
      } else {
        handler?(runModal())
      }
    }
  }

  // MARK: - NSSavePanel

  extension NSSavePanel {
    /// NSSavePanel is the superclass of NSOpenPanel, hence that
    /// this extension also applies to NSOpenPanel.
    public func beginSheetModal(
      at window: NSWindow?,
      completionHandler handler: @escaping (NSApplication.ModalResponse) -> ()
    ) {
      if let window = window ?? NSApp.keyWindow {
        beginSheetModal(for: window, completionHandler: handler)
      } else {
        handler(runModal())
      }
    }
  }

  // MARK: - NSButton

  extension NSButton {
    public convenience init(verbatim title: String, target: AnyObject?, action: Selector?) {
      self.init()
      self.title = title
      self.target = target
      self.action = action
      bezelStyle = .rounded
    }

    public convenience init(_ title: String, target: AnyObject?, action: Selector?) {
      self.init(verbatim: title.i18n, target: target, action: action)
    }

    @discardableResult
    public func controlSize(_ size: NSControl.ControlSize) -> NSButton {
      cell?.controlSize = size
      return self
    }

    @discardableResult
    public func withNarrowedFont(size fontSize: Double? = nil) -> NSButton {
      let currentSize = fontSize ?? font?.pointSize ?? NSFont.systemFontSize
      font = .narrowedFont(size: currentSize)
      return self
    }
  }

  // MARK: - NSFont Narrowed Font

  extension NSFont {
    public static func narrowedFont(size: CGFloat) -> NSFont {
      let base = NSFont.systemFont(ofSize: size)
      let candidate = NSFontManager.shared.convert(base, toHaveTrait: .condensedFontMask)
      if candidate.fontDescriptor.symbolicTraits.contains(.condensed) {
        return candidate
      }
      return NSFont(name: "ArialNarrow", size: size) ?? base
    }
  }

  // MARK: - Convenient Constructor for NSEdgeInsets.

  extension NSEdgeInsets {
    public static func new(
      all: CGFloat? = nil,
      top: CGFloat? = nil,
      bottom: CGFloat? = nil,
      left: CGFloat? = nil,
      right: CGFloat? = nil
    )
      -> NSEdgeInsets {
      NSEdgeInsets(
        top: top ?? all ?? 0,
        left: left ?? all ?? 0,
        bottom: bottom ?? all ?? 0,
        right: right ?? all ?? 0
      )
    }
  }

  // MARK: - NSView PinEdges API.

  extension NSView {
    public func pinEdges(to view: NSView) {
      translatesAutoresizingMaskIntoConstraints = false
      let constraints = [
        NSLayoutConstraint(
          item: self,
          attribute: .top,
          relatedBy: .equal,
          toItem: view,
          attribute: .top,
          multiplier: 1,
          constant: 0
        ),
        NSLayoutConstraint(
          item: self,
          attribute: .leading,
          relatedBy: .equal,
          toItem: view,
          attribute: .leading,
          multiplier: 1,
          constant: 0
        ),
        NSLayoutConstraint(
          item: self,
          attribute: .trailing,
          relatedBy: .equal,
          toItem: view,
          attribute: .trailing,
          multiplier: 1,
          constant: 0
        ),
        NSLayoutConstraint(
          item: self,
          attribute: .bottom,
          relatedBy: .equal,
          toItem: view,
          attribute: .bottom,
          multiplier: 1,
          constant: 0
        ),
      ]
      view.addConstraints(constraints)
    }
  }

  // MARK: - Constrains and Box Container Modifier.

  extension NSView {
    @discardableResult
    /// 把本視圖包進一顆自繪之 `AKBox`（取代 `NSBox`：後者每顆約 14.6KB AG）。
    public func boxed(title: String = "") -> AKBox {
      let maxDimension = fittingSize
      let result = AKBox()
      result.title = title.i18n
      let minWidth = Swift.max(maxDimension.width + 12, result.intrinsicContentSize.width)
      let minHeight = Swift.max(
        maxDimension.height + result.titleRect.height + 14,
        result.intrinsicContentSize.height
      )
      _ = result.makeSimpleConstraint(.width, relation: .greaterThanOrEqual, value: minWidth)
      _ = result.makeSimpleConstraint(.height, relation: .greaterThanOrEqual, value: minHeight)
      result.contentView = self
      if let this = self as? NSStackView, this.orientation == .horizontal {
        this.spacing = 0
      }
      return result
    }

    public func makeSimpleConstraint(
      _ attribute: NSLayoutConstraint.Attribute,
      relation givenRelation: NSLayoutConstraint.Relation,
      value: CGFloat?
    )
      -> NSView {
      translatesAutoresizingMaskIntoConstraints = false
      guard let givenValue = value, givenValue >= 0 else { return self }
      var handled = false
      constraints.forEach { constraint in
        guard constraint.firstAttribute == attribute else { return }
        switch (constraint.relation, givenRelation) {
        case (.lessThanOrEqual, .lessThanOrEqual):
          constraint.constant = Swift.min(givenValue, constraint.constant)
          handled = true
        case (.lessThanOrEqual, .equal):
          constraint.constant = Swift.max(givenValue, constraint.constant)
          handled = true
        case (.lessThanOrEqual, .greaterThanOrEqual):
          switch givenValue {
          case constraint.constant, ..<constraint.constant: // Smaller & Equal
            handled = false
          default: // Bigger
            removeConstraint(constraint)
            handled = false
          }
        case (.equal, .lessThanOrEqual):
          constraint.constant = Swift.min(givenValue, constraint.constant)
          handled = true
        case (.equal, .equal):
          constraint.constant = Swift.min(givenValue, constraint.constant) // 往往都是外圍容器最後賦值，所以取最小值。
          handled = true
        case (.equal, .greaterThanOrEqual):
          constraint.constant = Swift.max(givenValue, constraint.constant)
          handled = true
        case (.greaterThanOrEqual, .lessThanOrEqual):
          switch givenValue {
          case ..<constraint.constant: // Smaller
            removeConstraint(constraint)
            handled = false
          default: // Bigger & Equal
            handled = false
          }
        case (.greaterThanOrEqual, .equal):
          constraint.constant = Swift.max(givenValue, constraint.constant)
          handled = true
        case (.greaterThanOrEqual, .greaterThanOrEqual):
          constraint.constant = Swift.max(givenValue, constraint.constant)
          handled = true
        default: break
        }
      }
      guard !handled else { return self }
      let widthConstraint = NSLayoutConstraint(
        item: self, attribute: attribute, relatedBy: givenRelation, toItem: nil,
        attribute: NSLayoutConstraint.Attribute.notAnAttribute, multiplier: 1, constant: givenValue
      )
      addConstraint(widthConstraint)
      return self
    }
  }

  // MARK: - Stacks

  extension NSStackView {
    /// 橫向分節之欄間留白：分隔線兩側各留此寬。與 `SettingsPanesCocoa.contentHalfWidth` 共用，
    /// 以免兩處各寫一個 13 而漂移。
    public static let sectionColumnGap: CGFloat = 13

    public var requiresConstraintBasedLayout: Bool {
      true
    }

    public static func buildSection(
      _ orientation: NSUserInterfaceLayoutOrientation = .vertical,
      spacing: CGFloat? = nil,
      width: CGFloat? = nil,
      withDividers: Bool = true,
      @ArrayBuilder<NSView?> views: () -> [NSView?]
    )
      -> NSStackView? {
      let viewsRendered = views().compactMap {
        // 下述註解是用來協助偵錯的。
        // $0?.wantsLayer = true
        // $0?.layer?.backgroundColor = NSColor.red.cgColor
        $0
      }
      guard !viewsRendered.isEmpty else { return nil }
      var itemWidth = width
      if let width = width, orientation == .horizontal, !viewsRendered.isEmpty {
        // 分欄寬度須扣掉欄間留白與分隔線；留白取 13pt，與 SwiftUI 側之
        // `HStack(spacing: NSFont.systemFontSize)` 對齊。邊距 8pt 即 `withInsets` 之四邊各 4。
        // 此處另行組裝（不以 `Array.stack(divider:)`）：後者以 gravity area 置入子視圖，
        // `equalSpacing` 於此不分配留白，兩欄會貼在一起、讀起來像一整條長列（P389 之 regression）。
        // 改以顯式留白視圖夾住分隔線，欄距即為定值。
        let count = CGFloat(viewsRendered.count)
        let gap: CGFloat = NSStackView.sectionColumnGap
        let dividerTotal = withDividers ? (count - 1) * (gap * 2 + 1) : (count - 1) * gap
        // 欄寬之和須等於 `width`（不含 `withInsets` 之八點）：分節之外框＝內容＋八點內距，
        // 與縱向分節同寬；先前多扣了那八點，令兩欄之區塊框比其餘各框窄八點（P390 之 regression）。
        itemWidth = Swift.max(0, (width - dividerTotal) / count)
        var items: [NSView?] = []
        for (index, view) in viewsRendered.enumerated() {
          if index > 0, withDividers {
            let divider = SectionDividerView()
            _ = divider.makeSimpleConstraint(.width, relation: .equal, value: gap * 2 + 1)
            items.append(divider)
          } else if index > 0 {
            let pad = NSView()
            _ = pad.makeSimpleConstraint(.width, relation: .equal, value: gap)
            items.append(pad)
          }
          _ = view.makeSimpleConstraint(.width, relation: .equal, value: itemWidth)
          items.append(view)
        }
        return build(.horizontal, divider: false, spacing: 0) {
          for item in items { item }
        }?
          .withInsets(.new(all: 4))
      }
      func giveViews() -> [NSView?] { viewsRendered }
      let result = build(
        orientation,
        divider: withDividers,
        spacing: spacing,
        width: itemWidth,
        views: giveViews
      )?
        .withInsets(.new(all: 4))
      // 退出 autoresizing：`boxed()` 會對本節叫 `fittingSize`，而彼時它尚未入窗、仍帶 autoresizing
      // mask——寬／高被釘在 0，便與子視圖之 == 寬約束（如 `contentWidth`）及分隔線之 height == 1
      // 互斥，AppKit 逐條記下不可滿足約束並斷開（實測 Keyboard 面板一次建置 317 筆、約佔其耗時
      // 三分之一；10.9 之 os_log 更慢，此即舊版「點分頁要等兩秒」之主因）。`fittingSize` 不需要
      // 該 mask 也量得出實需尺寸。
      result?.translatesAutoresizingMaskIntoConstraints = false
      return result
    }

    public static func build(
      _ orientation: NSUserInterfaceLayoutOrientation,
      divider: Bool = false,
      spacing: CGFloat? = nil,
      width: CGFloat? = nil,
      height: CGFloat? = nil,
      insets: NSEdgeInsets? = nil,
      @ArrayBuilder<NSView?> views: () -> [NSView?]
    )
      -> NSStackView? {
      let result = views().compactMap {
        $0?
          .makeSimpleConstraint(.width, relation: .equal, value: width)
          .makeSimpleConstraint(.height, relation: .equal, value: height)
      }
      guard !result.isEmpty else { return nil }
      return result.stack(orientation, divider: divider, spacing: spacing)?.withInsets(insets)
    }

    public func withInsets(_ newValue: NSEdgeInsets?) -> NSStackView {
      edgeInsets = newValue ?? edgeInsets
      return self
    }
  }

  extension Array where Element == NSView {
    public func stack(
      _ orientation: NSUserInterfaceLayoutOrientation,
      divider: Bool = false,
      spacing: CGFloat? = nil,
      insets: NSEdgeInsets? = nil
    )
      -> NSStackView? {
      guard !isEmpty else { return nil }
      return mainSync {
        let outerStack = NSStackView()
        if #unavailable(macOS 10.11) {
          outerStack.hasEqualSpacing = true
        } else {
          outerStack.distribution = .equalSpacing
        }
        outerStack.orientation = orientation

        if #unavailable(macOS 10.10) {
          outerStack.spacing = Swift.max(1, outerStack.spacing) - 1
        }
        outerStack.spacing = spacing ?? outerStack.spacing

        outerStack.setHuggingPriority(.fittingSizeCompression, for: .horizontal)
        outerStack.setHuggingPriority(.fittingSizeCompression, for: .vertical)

        forEach { subView in
          if divider, !outerStack.views.isEmpty {
            let divider = NSView()
            divider.wantsLayer = true
            divider.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor
            switch orientation {
            case .horizontal:
              _ = divider.makeSimpleConstraint(.width, relation: .equal, value: 1)
            case .vertical:
              _ = divider.makeSimpleConstraint(.height, relation: .equal, value: 1)
            @unknown default: break
            }
            divider.translatesAutoresizingMaskIntoConstraints = false
            outerStack.addView(divider, in: orientation == .horizontal ? .leading : .top)
          }
          // 不在這裡排版：`subView` 尚未入窗，逐顆 `layoutSubtreeIfNeeded()` 會令每一列各自啟動一次
          // Auto Layout（實測 Keyboard 面板之建置，2712 個主執行緒樣本中有 2086 個落在
          // `_layoutSubtreeIfNeededAndAllowTemporaryEngine:`）；而下面要讀的 `intrinsicContentSize`
          // 本就不需排版。移除後 Keyboard 之 `loadView` 73.9 → 31.1ms，逐頁截圖核對無異（P389）。
          // 子視圖已有自訂 == 寬/高者不再補 ≥ intrinsic（否則 makeSimpleConstraint 的 (.equal, .greaterThanOrEqual) 分支會把 == 拉高成 intrinsicContentSize、使 path 等控件塞不回容器而觸發衝突）。
          let hasEqualHeight = subView.constraints.contains {
            $0.firstAttribute == .height && $0.relation == .equal
          }
          let hasEqualWidth = subView.constraints.contains {
            $0.firstAttribute == .width && $0.relation == .equal
          }
          switch orientation {
          case .horizontal:
            if !hasEqualHeight {
              _ = subView.makeSimpleConstraint(
                .height,
                relation: .greaterThanOrEqual,
                value: subView.intrinsicContentSize.height
              )
            }
            if !hasEqualWidth {
              _ = subView.makeSimpleConstraint(
                .width,
                relation: .greaterThanOrEqual,
                value: subView.intrinsicContentSize.width
              )
            }
          case .vertical:
            if !hasEqualWidth {
              _ = subView.makeSimpleConstraint(
                .width,
                relation: .greaterThanOrEqual,
                value: subView.intrinsicContentSize.width
              )
            }
            if !hasEqualHeight {
              _ = subView.makeSimpleConstraint(
                .height,
                relation: .greaterThanOrEqual,
                value: subView.intrinsicContentSize.height
              )
            }
          @unknown default: break
          }
          subView.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
          subView.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
          subView.translatesAutoresizingMaskIntoConstraints = false
          outerStack.addView(subView, in: orientation == .horizontal ? .leading : .top)
        }

        switch orientation {
        case .horizontal:
          outerStack.alignment = .centerY
        case .vertical:
          outerStack.alignment = .leading
        @unknown default: break
        }
        return outerStack.withInsets(insets)
      }
    }
  }

  // MARK: - NSTabView

  extension NSTabView {
    public struct TabPage {
      // MARK: Lifecycle

      public init?(title: String, view: NSView?) {
        self.title = title
        guard let view = view else { return nil }
        self.view = view
      }

      public init(title: String, view: NSView) {
        self.title = title
        self.view = view
      }

      public init?(title: String, @ArrayBuilder<NSView?> views: () -> [NSView?]) {
        self.title = title
        let viewsRendered = views()
        guard !viewsRendered.isEmpty else { return nil }
        func giveViews() -> [NSView?] { viewsRendered }
        let result = mainSync {
          NSStackView.build(.vertical, insets: .new(all: 14, top: 0), views: giveViews)
        }
        guard let result = result else { return nil }
        self.view = result
      }

      // MARK: Public

      public let title: String
      public let view: NSView
    }

    public static func build(
      @ArrayBuilder<TabPage?> pages: () -> [TabPage?]
    )
      -> NSTabView? {
      let tabPages = pages().compactMap { $0 }
      guard !tabPages.isEmpty else { return nil }
      let finalTabView = NSTabView()
      tabPages.forEach { currentPage in
        finalTabView.addTabViewItem({
          let currentItem = NSTabViewItem(identifier: UUID())
          currentItem.label = currentPage.title.i18n
          let stacked = NSStackView.build(.vertical) {
            currentPage.view
          }
          stacked?.alignment = .centerX
          currentItem.view = stacked
          return currentItem
        }())
      }
      return finalTabView
    }
  }

  // MARK: - NSMenu

  extension NSMenu {
    @discardableResult
    public func appendItems(
      _ target: AnyObject? = nil,
      @ArrayBuilder<NSMenuItem?> items: () -> [NSMenuItem?]
    )
      -> NSMenu {
      let theItems = items()
      for currentItem in theItems {
        guard let currentItem = currentItem else { continue }
        addItem(currentItem)
        guard let target = target else { continue }
        currentItem.target = target
        currentItem.submenu?.propagateTarget(target)
      }
      return self
    }

    @discardableResult
    public func propagateTarget(_ obj: AnyObject?) -> NSMenu {
      for currentItem in items {
        currentItem.target = obj
        currentItem.submenu?.propagateTarget(obj)
      }
      return self
    }

    public static func buildSubMenu(
      verbatim: String?,
      @ArrayBuilder<NSMenuItem?> items: () -> [NSMenuItem?]
    )
      -> NSMenuItem? {
      guard let verbatim = verbatim, !verbatim.isEmpty else { return nil }
      let newItem = NSMenu.Item(verbatim: verbatim)
      newItem?.submenu = .init(title: verbatim).appendItems(items: items)
      return newItem
    }

    public static func buildSubMenu(
      _ title: String?,
      @ArrayBuilder<NSMenuItem?> items: () -> [NSMenuItem?]
    )
      -> NSMenuItem? {
      guard let title = title?.i18n, !title.isEmpty else { return nil }
      return buildSubMenu(verbatim: title, items: items)
    }

    public typealias Item = NSMenuItem
  }

  extension Array where Element == NSMenuItem? {
    public func propagateTarget(_ obj: AnyObject?) {
      forEach { currentItem in
        guard let currentItem = currentItem else { return }
        currentItem.target = obj
        currentItem.submenu?.propagateTarget(obj)
      }
    }
  }

  extension NSMenuItem {
    public convenience init?(verbatim: String?) {
      guard let verbatim = verbatim, !verbatim.isEmpty else { return nil }
      self.init(title: verbatim, action: nil, keyEquivalent: "")
    }

    public convenience init?(_ title: String?) {
      guard let title = title?.i18n, !title.isEmpty else { return nil }
      self.init(verbatim: title)
    }

    @discardableResult
    public func hotkey(
      _ keyEquivalent: String,
      mask: NSEvent.ModifierFlags? = nil
    )
      -> NSMenuItem {
      keyEquivalentModifierMask = mask ?? keyEquivalentModifierMask
      self.keyEquivalent = keyEquivalent
      return self
    }

    @discardableResult
    public func alternated(_ assured: Bool = true) -> NSMenuItem {
      isAlternate = assured
      keyEquivalentModifierMask = .option
      return self
    }

    @discardableResult
    public func withTarget(_ target: AnyObject?) -> NSMenuItem {
      self.target = target
      return self
    }

    @discardableResult
    public func visible(_ isVisible: Bool) -> NSMenuItem {
      isHidden = !isVisible
      return self
    }

    @discardableResult
    public func disabled(_ isDisabled: Bool) -> NSMenuItem {
      isEnabled = !isDisabled
      return self
    }

    @discardableResult
    public func state(_ givenState: Bool) -> NSMenuItem {
      state = givenState ? .on : .off
      return self
    }

    @discardableResult
    public func act(_ action: Selector) -> NSMenuItem {
      self.action = action
      return self
    }

    private static var trampolineKey: NSMutex<UInt8> = .init(0)

    @discardableResult
    public func act(_ block: @escaping ((() -> ())?) -> ()) -> NSMenuItem {
      Self.trampolineKey.withLock { key in
        let oldTrampoline = objc_getAssociatedObject(self, &key) as? NSMenuActionTrampoline
        let oldBlock = oldTrampoline?.actionBlock
        objc_setAssociatedObject(self, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let trampoline = NSMenuActionTrampoline(block: { block(oldBlock) })
        self.target = trampoline
        self.action = #selector(NSMenuActionTrampoline.fire(_:))
        objc_setAssociatedObject(self, &key, trampoline, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      }
      return self
    }

    @discardableResult
    public func nulled(_ condition: Bool) -> NSMenuItem? {
      condition ? nil : self
    }

    @discardableResult
    public func mask(_ flags: NSEvent.ModifierFlags) -> NSMenuItem {
      keyEquivalentModifierMask = flags
      return self
    }

    @discardableResult
    public func represent(_ object: Any?) -> NSMenuItem {
      representedObject = object
      return self
    }

    @discardableResult
    public func tag(_ givenTag: Int?) -> NSMenuItem {
      guard let givenTag = givenTag else { return self }
      tag = givenTag
      return self
    }
  }

  // MARK: - NSFileDragRetrieverButton

  @objcMembers
  public final class NSFileDragRetrieverButton: NSButton {
    // MARK: Lifecycle

    public convenience init(
      _ givenTitle: String? = nil,
      target: AnyObject? = nil,
      action: Selector? = nil,
      postDrag: ((URL) -> ())? = nil
    ) {
      self.init(
        verbatim: givenTitle?.i18n,
        target: target,
        action: action,
        postDrag: postDrag
      )
    }

    public init(
      verbatim givenTitle: String? = nil,
      target: AnyObject? = nil,
      action: Selector? = nil,
      postDrag: ((URL) -> ())? = nil
    ) {
      super.init(frame: .zero)
      bezelStyle = .rounded
      title = givenTitle ?? "DRAG FILE TO HERE"
      registerForDraggedTypes([.kUTTypeFileURL])
      self.target = target ?? self
      self.action = action
      self.postDragHandler = postDrag ?? postDragHandler
    }

    required init?(coder: NSCoder) {
      super.init(coder: coder)
    }

    // MARK: Public

    public var postDragHandler: ((URL) -> ()) = { url in
      NSSound.beep()
      print(url.description)
    }

    public var allowedTypes: [String] = ["txt"]

    override public func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      checkExtension(sender) ? .copy : NSDragOperation()
    }

    override public func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      guard let pasteboard = sender.draggingPasteboard.propertyList(
        forType: NSPasteboard.PasteboardType.kNSFilenamesPboardType
      ) as? [String], let path = pasteboard.first else {
        print("failure")
        return false
      }

      postDragHandler(URL(fileURLWithPath: path))
      return true
    }

    // MARK: Fileprivate

    fileprivate func checkExtension(_ drag: NSDraggingInfo) -> Bool {
      guard let pasteboard = drag.draggingPasteboard.propertyList(
        forType: NSPasteboard.PasteboardType.kNSFilenamesPboardType
      ) as? [String], let path = pasteboard.first else {
        return false
      }

      let suffix = URL(fileURLWithPath: path).pathExtension
      for ext in allowedTypes {
        if ext.lowercased() == suffix {
          return true
        }
      }
      return false
    }
  }

#endif

// MARK: - SectionDividerView

/// 橫向分節之欄間分隔：寬度含兩側留白，繪製時只在正中央畫 1pt 灰線。
/// 以一顆視圖同時表達「留白＋線」，免去兩顆留白視圖之版面成本（P389）。
final class SectionDividerView: NSView {
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    NSColor.gray.withAlphaComponent(0.2).setFill()
    let line = NSRect(x: bounds.midX - 0.5, y: bounds.minY, width: 1, height: bounds.height)
    line.fill()
  }
}
