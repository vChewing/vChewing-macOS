// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// 這其實是 UserDefRenderable 的另一個版本，但用的是 AppKit 而非 SwiftUI。

import AppKit
import Foundation
import ObjectiveC

// MARK: - UserDefRenderableCocoa

public final class UserDefRenderableCocoa: NSObject, Identifiable {
  // MARK: Lifecycle

  public init(def: UserDef) {
    self.def = def
    if let rawOptions = def.metaData?.options, !rawOptions.isEmpty {
      var newOptions: [Int: String] = [:]
      rawOptions.forEach { key, value in
        newOptions[key] = value.i18n
      }
      let descending = def.displaysOptionsDescending
      self.optionsLocalized = rawOptions.sorted(by: {
        descending ? $0.key > $1.key : $0.key < $1.key
      })
    } else {
      self.optionsLocalized = []
    }

    var objOptions = [(String, String)?]()
    var intOptions = [(Int, String)?]()
    checkDef: switch def {
    case .kAlphanumericalKeyboardLayout:
      IMKHelper.allowedAlphanumericalTISInputSources.forEach { currentTIS in
        objOptions.append((currentTIS.id, currentTIS.titleLocalized))
      }
      self.optionsLocalizedAsIdentifiables = objOptions
    case .kBasicKeyboardLayout:
      IMKHelper.allowedBasicLayoutsAsTISInputSources.forEach { currentTIS in
        guard let currentTIS = currentTIS else {
          objOptions.append(nil)
          return
        }
        objOptions.append((currentTIS.id, currentTIS.titleLocalized))
      }
      self.optionsLocalizedAsIdentifiables = objOptions
    case .kKeyboardParser4Dualpin, .kKeyboardParser4Pinyin, .kKeyboardParser4Zhuyin:
      KeyboardParser.allCases.forEach { currentParser in
        // 注音／拼音／雙拼分裂後，各自的選項只列示其值域內的 parser。
        switch def {
        case .kKeyboardParser4Zhuyin where !currentParser.isZhuyin: return
        case .kKeyboardParser4Pinyin where !currentParser.isPinyin: return
        case .kKeyboardParser4Dualpin where !currentParser.isDualpin: return
        default: break
        }
        if [7, 100, 200].contains(currentParser.rawValue) { intOptions.append(nil) }
        intOptions.append((currentParser.rawValue, currentParser.localizedMenuName))
      }
      self.optionsLocalized = intOptions
    default: break checkDef
    }

    super.init()
    guard let metaData = def.metaData else {
      self.inlineDescriptionLocalized = nil
      return
    }
    var stringStack = [String]()
    if let promptText = metaData.inlinePrompt?.i18n, !promptText.isEmpty {
      stringStack.append(promptText)
    }
    if let descText = metaData.description?.i18n, !descText.isEmpty {
      stringStack.append(descText)
    }
    if metaData.minimumOS > 10.9 {
      var strOSReq = " "
      strOSReq += String(
        format: "i18n:InfoMessage.FeatureRequiresMacOS:%@".i18n, arguments: ["12.0"]
      )
      stringStack.append(strOSReq)
    }
    self.currentControl = renderFunctionControl()
    guard !stringStack.isEmpty else {
      self.inlineDescriptionLocalized = nil
      return
    }
    self.inlineDescriptionLocalized = stringStack.joined(separator: "\n")
  }

  // MARK: Public

  public let def: UserDef
  public var optionsLocalized: [(Int, String)?]
  public var inlineDescriptionLocalized: String?
  public var hideTitle: Bool = false
  public var mainViewOverride: (() -> NSView?)?
  public var currentControl: NSControl?
  public var tinySize: Bool = false

  public var id: String { def.rawValue }

  // MARK: Private

  private var optionsLocalizedAsIdentifiables: [(String, String)?] = [] // 非 Int 型資料專用（例：鍵盤佈局選擇器）。
}

extension UserDefRenderableCocoa {
  public func render(fixWidth fixedWith: CGFloat? = nil) -> NSView? {
    makeManualRow(fixWidth: fixedWith)
  }

  /// 以 `AKManualStackView` 手排一列：主列（標題、彈性空白、控件）＋說明文字。
  /// 不建 `NSStackView`、不建容器或間隔視圖、不為列內子視圖加約束（P390）。
  private func makeManualRow(fixWidth: CGFloat?) -> NSView? {
    let override = mainViewOverride?()
    let control: NSView? = override ?? currentControl ?? renderFunctionControl()

    var titleLabel: NSLabelView?
    if override == nil, !hideTitle, let strTitle = def.metaData?.shortTitle {
      titleLabel = strTitle.makeNSLabel()
    }

    var controlSize = NSSize.zero
    if let control {
      controlSize = Self.detachFromAutoLayout(control)
      if controlSize.width <= 0 { controlSize = control.fittingSize }
    }

    let gap = NSFont.systemFontSize
    let titleNaturalWidth = titleLabel.map { $0.fittingSize.width } ?? 0
    let width = fixWidth ?? (titleNaturalWidth + gap + controlSize.width)

    var titleSize = NSSize.zero
    var lineHeight = controlSize.height
    if let titleLabel {
      // 主列有兩道間距（標題—彈性空白、彈性空白—控件），故須扣兩份；只扣一份會令控件
      // 凸出列右緣（10.9 之窄容器下即被視窗切邊）。
      let titleWidth = Swift.max(width - controlSize.width - gap * 2, 0)
      titleLabel.preferredMaxLayoutWidth = titleWidth
      let height = Self.height(of: titleLabel, width: titleWidth)
      titleSize = NSSize(width: titleWidth, height: height)
      lineHeight = Swift.max(lineHeight, height)
    }
    if width <= 0 { return nil }

    let line = AKManualStackView(.horizontal, spacing: gap)
    line.crossAlignment = .center
    if let titleLabel {
      line.addArrangedSubview(titleLabel, size: titleSize)
      line.addArrangedSubview(NSView(), size: NSSize(width: 0, height: 0), flexible: true)
    }
    if let control, controlSize.width > 0, controlSize.height > 0 {
      line.addArrangedSubview(
        control,
        size: NSSize(width: controlSize.width, height: controlSize.height)
      )
    }
    line.frame.size = NSSize(width: width, height: lineHeight)

    var descLabel: NSLabelView?
    var descSize = NSSize.zero
    if let text = inlineDescriptionLocalized {
      let label = text.makeNSLabel(descriptive: true)
      if #available(macOS 10.10, *), tinySize {
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      }
      label.preferredMaxLayoutWidth = width
      let height = Self.height(of: label, width: width)
      descSize = NSSize(width: width, height: height)
      label.frame.size = descSize
      descLabel = label
    }

    let row = AKManualStackView(.vertical, spacing: 2)
    row.crossAlignment = .leading
    row.addArrangedSubview(line, size: NSSize(width: width, height: lineHeight))
    var rowHeight = lineHeight
    if let descLabel, descSize.height > 0 {
      row.addArrangedSubview(descLabel, size: descSize)
      rowHeight += 2 + descSize.height
    }
    row.frame.size = NSSize(width: width, height: rowHeight)
    _ = row.makeSimpleConstraint(.width, relation: .equal, value: width)
    _ = row.makeSimpleConstraint(.height, relation: .equal, value: rowHeight)
    return row
  }

  /// 令子視圖退出 Auto Layout：取其 `==` 寬高約束之常數為尺寸，然後移除該等約束。
  private static func detachFromAutoLayout(_ view: NSView) -> NSSize {
    // 以 `intrinsicContentSize` 為先：10.9 之 `fittingSize` 對未入窗且無約束之自繪控件會回報過大之高度
    // （實測列高因此多出一截）。控件皆有覆寫 `intrinsicContentSize`；無效時才退回 `fittingSize`。
    var size = view.intrinsicContentSize
    // `NSView.noIntrinsicMetric` 為 -1（10.11 才有該常數名），故以 ≤ 0 判之。
    if size.width <= 0 || size.height <= 0 {
      size = view.fittingSize
    }
    var removals: [NSLayoutConstraint] = []
    for constraint in view.constraints
      where constraint.firstItem as? NSView === view
      && constraint.secondItem == nil
      && constraint.relation == .equal {
      switch constraint.firstAttribute {
      case .width: size.width = constraint.constant
      case .height: size.height = constraint.constant
      default: continue
      }
      removals.append(constraint)
    }
    view.removeConstraints(removals)
    view.translatesAutoresizingMaskIntoConstraints = true
    return size
  }

  /// 量標籤在給定寬度下之實高：取其自身之 `intrinsicContentSize`（與其繪製同一條排版路徑），
  /// 無效時才以有界高度提案重算。`AKLabelView` 非 `NSControl`，無 `cell` 可量。
  private static func height(of label: NSLabelView, width: CGFloat) -> CGFloat {
    guard width > 0 else { return 0 }
    label.preferredMaxLayoutWidth = width
    let measured = label.intrinsicContentSize.height
    if measured > 0, measured < 10_000 { return ceil(measured) }
    let string = label.attributedStringValue
    guard string.length > 0 else { return 0 }
    let rect = string.boundingRect(
      with: NSSize(width: width, height: 10_000),
      options: [.usesLineFragmentOrigin, .usesFontLeading]
    )
    return ceil(rect.height)
  }

  public func renderDescription(fixedWidth: CGFloat? = nil) -> NSLabelView? {
    guard let text = inlineDescriptionLocalized else { return nil }
    let textField = text.makeNSLabel(descriptive: true)
    if #unavailable(macOS 10.10) {
      // 10.9：無小號語義，維持預設字型。
    } else if tinySize {
      textField.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    }
    textField.preferredMaxLayoutWidth = fixedWidth ?? 0
    if let fixedWidth = fixedWidth {
      _ = textField.makeSimpleConstraint(.width, relation: .lessThanOrEqual, value: fixedWidth)
      _ = textField.makeSimpleConstraint(
        .height,
        relation: .lessThanOrEqual,
        value: textField.fittingSize.height
      )
    }
    return textField
  }

  public func renderMainLine(fixedWidth: CGFloat? = nil) -> NSView? {
    if let mainViewOverride = mainViewOverride {
      return mainViewOverride()
    }
    guard let control: NSView = currentControl ?? renderFunctionControl() else { return nil }
    let controlWidth = control.fittingSize.width
    let textLabel: NSLabelView? = {
      if !hideTitle, let strTitle = def.metaData?.shortTitle {
        return strTitle.makeNSLabel()
      }
      return nil
    }()
    let result = NSStackView.build(.horizontal) {
      if !hideTitle, let textlabel = textLabel {
        textlabel
        NSView()
      }
      control
    }
    if let fixedWidth = fixedWidth, let textLabel = textLabel {
      let specifiedWidth = fixedWidth - controlWidth - NSFont.systemFontSize
      textLabel.preferredMaxLayoutWidth = specifiedWidth
      _ = textLabel.makeSimpleConstraint(.width, relation: .lessThanOrEqual, value: specifiedWidth)
      _ = textLabel.makeSimpleConstraint(
        .height,
        relation: .lessThanOrEqual,
        value: textLabel.fittingSize.height
      )
    }
    return result
  }

  private func renderFunctionControl() -> NSControl? {
    var result: NSControl? {
      switch def.dataType {
      case .string where def == .kCandidateKeys:
        let comboBox = AKComboBox()
        _ = comboBox.makeSimpleConstraint(.width, relation: .equal, value: 128)
        comboBox.font = NSFont.systemFont(ofSize: 12)
        comboBox.suggestions = CandidateKey.suggestions
        comboBox.stringValue = def.stringValueFromDefaultsStore()
        return comboBox
      case .bool where optionsLocalized.isEmpty:
        // 自繪核取方塊：macOS 26／27 之原生 `NSButton`／`NSSwitch` 於進視窗後會為每顆控制項
        // 建立 AttributeGraph 屬性（實測每顆約 34.5K AG），自繪者為 0（見 P387 之量測）。
        let checkBox: NSControl = AKSwitch()
        if let checkBox = checkBox as? AKSwitch {
          checkBox.accessibilityLabelText = def.metaData?.shortTitle?.i18n
          // 不在這裡用 `NSUserDefaultsController` 之 `.value` 繫結：那條路只寫
          // `UserDefaults.standard`，繞過了可注入之 `OSUtils.defaultsStore`（P398）。
          // 初始值亦自同一儲存後端讀取，如此未寫入之鍵會與 `PrefMgr` 之預設值一致。
          checkBox.isOn = def.boolValueFromDefaultsStore()
        }

        // 特殊情形開始：部分控件有啟用條件，條件不滿足則變灰。
        checkDef: switch def {
        case .kAlwaysExpandCandidateWindow:
          checkBox.bind(
            .enabled,
            to: NSUserDefaultsController.shared,
            withKeyPath: "values.\(UserDef.kCandidateWindowShowOnlyOneLine.rawValue)",
            options: [
              .valueTransformerName: NSValueTransformerName.negateBooleanTransformerName,
            ]
          )
        case .kUseDynamicCandidateWindowOrigin:
          checkBox.bind(
            .enabled,
            to: NSUserDefaultsController.shared,
            withKeyPath: "values.\(UserDef.kUseRearCursorMode.rawValue)",
            options: [
              .valueTransformerName: NSValueTransformerName.negateBooleanTransformerName,
            ]
          )
        default: break checkDef
        }
        // 特殊情形結束

        return checkBox
      case .integer, .double,
           .bool where !optionsLocalized.isEmpty,
           .string where !optionsLocalized.isEmpty,
           .string where !optionsLocalizedAsIdentifiables.isEmpty:
        let dropMenu: NSMenu = .init()
        // 自繪下拉選單：原生 `NSPopUpButton` 於進視窗後會為每個選單項目建立 AG 屬性與物件
        // （實測每項約 9.4K AG、59K 足跡）；自繪者僅在按下時才把既有 `NSMenu` 交給系統。
        let btnPopup = AKPopUpButton()
        btnPopup.accessibilityLabelText = def.metaData?.shortTitle?.i18n
        var itemShouldBeChosen: NSMenuItem?
        if !optionsLocalizedAsIdentifiables.isEmpty {
          optionsLocalizedAsIdentifiables.forEach { entity in
            guard let obj = entity?.0, let title = entity?.1.i18n else {
              dropMenu.addItem(.separator())
              return
            }
            let newItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            newItem.representedObject = .init(obj)
            if obj == OSUtils.defaultsStore.object(forKey: def.rawValue) as? String {
              itemShouldBeChosen = newItem
            }
            dropMenu.addItem(newItem)
          }
        } else {
          // 三個排列槽若只以預設值直寫 `UserDefaults`，`PrefMgr.keyboardParser` 的
          // 分流（槽位＋`pinyinTypingEnabled` 等閘門）一概不發生——與「直接設定」之按鈕
          // 走的是不同條路，選了等於沒選（P364）。故改走與按鈕相同的入口。
          if Self.parserSlots.contains(def) {
            let proxy = ParserSlotActionProxy()
            btnPopup.target = proxy
            btnPopup.action = #selector(ParserSlotActionProxy.apply(_:))
            objc_setAssociatedObject(
              btnPopup, &Self.parserSlotProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN
            )
          }
          optionsLocalized.forEach { entity in
            // nil 佔位只有在「上方已有內容」時才畫成分隔線；開頭或連續的 nil 直接略過。
            guard let tag = entity?.0, let title = entity?.1.i18n else {
              if !dropMenu.items.isEmpty, dropMenu.items.last?.isSeparatorItem != true {
                dropMenu.addItem(.separator())
              }
              return
            }
            let newItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            newItem.tag = tag
            if tag == OSUtils.defaultsStore.integer(forKey: def.rawValue) {
              itemShouldBeChosen = newItem
            }
            if Double(tag) == OSUtils.defaultsStore.double(forKey: def.rawValue) {
              itemShouldBeChosen = newItem
            }
            dropMenu.addItem(newItem)
          }
        }
        btnPopup.popupMenu = dropMenu
        btnPopup.font = NSFont.systemFont(ofSize: 12)
        btnPopup.setFrameSize(btnPopup.fittingSize)
        btnPopup.select(itemShouldBeChosen)
        // 非排列槽者：寫回偏好＋對外部變更保持同步；排列槽者已於上列接上專用代理。
        if !Self.parserSlots.contains(def) {
          let proxy = PopupPrefsActionProxy(
            userDef: def,
            objectMode: !optionsLocalizedAsIdentifiables.isEmpty,
            popup: btnPopup
          )
          btnPopup.target = proxy
          btnPopup.action = #selector(PopupPrefsActionProxy.commit(_:))
          objc_setAssociatedObject(
            btnPopup, &Self.popupProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN
          )
        }
        return btnPopup
      case .arrayOfStrings, .dictionary: return nil
      default: return nil
      }
    }
    if #unavailable(macOS 10.10) {
      // 10.9：無 `controlSize` 語義，維持原尺寸。
    } else if tinySize {
      result?.controlSize = .small
      return result?.makeSimpleConstraint(
        .height,
        relation: .greaterThanOrEqual,
        value: Swift.max(14, result?.fittingSize.height ?? 14)
      ) as? NSControl
    }
    return result?.makeSimpleConstraint(
      .height,
      relation: .greaterThanOrEqual,
      value: Swift.max(16, result?.fittingSize.height ?? 16)
    ) as? NSControl
  }
}

// MARK: - External Extensions.

extension UserDef {
  public func renderCocoa(
    fixWidth: CGFloat? = nil,
    extraOps: ((inout UserDefRenderableCocoa) -> ())? = nil
  )
    -> NSView? {
    var renderable = toCocoaRenderable()
    extraOps?(&renderable)
    renderable.installPrefsProxyIfNeeded()
    return renderable.render(fixWidth: fixWidth)
  }

  public func toCocoaRenderable() -> UserDefRenderableCocoa {
    .init(def: self)
  }
}

// MARK: - 三個排列槽之下拉選單（P364）

extension UserDefRenderableCocoa {
  /// 三個排列槽（其寫入須經 `PrefMgr.keyboardParser` 之分流，與「直接設定」之按鈕同路）。
  static let parserSlots: Set<UserDef> = [
    .kKeyboardParser4Zhuyin, .kKeyboardParser4Pinyin, .kKeyboardParser4Dualpin,
  ]

  nonisolated(unsafe) static var parserSlotProxyKey: UInt8 = 0
  nonisolated(unsafe) static var popupProxyKey: UInt8 = 0
  nonisolated(unsafe) static var boolProxyKey: UInt8 = 0
  nonisolated(unsafe) static var comboProxyKey: UInt8 = 0

  /// 須於各面板之 `extraOps` 接完 target/action 後呼叫：安裝各控制項之偏好寫回代理。
  public func installPrefsProxyIfNeeded() {
    installBoolProxyIfNeeded()
    installComboProxyIfNeeded()
  }

  /// 須於各面板之 `extraOps` 接完 target/action 後呼叫：那一層保留原動作，
  /// 但先將開關狀態寫回可注入之儲存後端。
  public func installBoolProxyIfNeeded() {
    guard let checkBox = currentControl as? AKSwitch else { return }
    guard !(checkBox.target is BoolPrefsActionProxy) else { return }
    let proxy = BoolPrefsActionProxy(
      userDef: def,
      originalTarget: checkBox.target,
      originalAction: checkBox.action,
      checkBox: checkBox
    )
    checkBox.target = proxy
    checkBox.action = #selector(BoolPrefsActionProxy.toggle(_:))
    objc_setAssociatedObject(
      checkBox, &UserDefRenderableCocoa.boolProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN
    )
  }

  /// 位元候選鍵之 combo box 寫回代理：先寫入注入儲存，再轉送既有 target/action。
  public func installComboProxyIfNeeded() {
    guard let comboBox = currentControl as? AKComboBox else { return }
    guard !(comboBox.target is TextPrefsActionProxy) else { return }
    let proxy = TextPrefsActionProxy(
      userDef: def,
      originalTarget: comboBox.target,
      originalAction: comboBox.action,
      comboBox: comboBox
    )
    comboBox.target = proxy
    comboBox.action = #selector(TextPrefsActionProxy.commit(_:))
    objc_setAssociatedObject(
      comboBox, &UserDefRenderableCocoa.comboProxyKey, proxy, .OBJC_ASSOCIATION_RETAIN
    )
  }
}

// MARK: - BoolPrefsActionProxy

/// 開關類偏好之寫回代理：先寫可注入之 `OSUtils.defaultsStore`，再轉送既有 target/action。
///
/// 何以不用 `NSUserDefaultsController` 之 `.value` 繫結：那條路只寫 `UserDefaults.standard`，
/// 與 `PrefMgr` 實際讀取之儲存後端不一致時（測試之記憶體容器、可除錯建置所注入之 suite），
/// 開關看似切換卻不會改變偏好，也不會令依附於該偏好之動作（如副廠核心辭典重載）生效（P398）。
final class BoolPrefsActionProxy: NSObject {
  // MARK: Lifecycle

  init(
    userDef: UserDef,
    originalTarget: AnyObject?,
    originalAction: Selector?,
    checkBox: AKSwitch
  ) {
    self.userDef = userDef
    self.originalTarget = originalTarget
    self.originalAction = originalAction
    self.checkBox = checkBox
    super.init()
    // 外部改寫（偏好按鈕、JSON 匯入）之被動同步；以 selector 式通知維持 10.9 可編性。
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(defaultsDidChange(_:)),
      name: UserDefaults.didChangeNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  // MARK: Internal

  @objc
  func defaultsDidChange(_: Notification) {
    checkBox?.isOn = userDef.boolValueFromDefaultsStore()
  }

  @objc
  func toggle(_ sender: NSControl) {
    guard let checkBox = sender as? AKSwitch else { return }
    OSUtils.defaultsStore.set(checkBox.isOn, forKey: userDef.rawValue)
    if let originalAction {
      NSApp.sendAction(originalAction, to: originalTarget, from: sender)
    }
  }

  // MARK: Private

  private let userDef: UserDef
  private weak var originalTarget: AnyObject?
  private let originalAction: Selector?
  private weak var checkBox: AKSwitch?
}

extension UserDef {
  /// 自可注入之儲存後端讀取布林偏好；未寫入時退回 `boolDefaultValue`。
  fileprivate func boolValueFromDefaultsStore() -> Bool {
    switch OSUtils.defaultsStore.object(forKey: rawValue) {
    case let value as Bool: return value
    case let value as NSNumber: return value.boolValue
    default: return boolDefaultValue
    }
  }

  /// 自可注入之儲存後端讀取字串偏好；未寫入時退回 `stringDefaultValue`。
  fileprivate func stringValueFromDefaultsStore() -> String {
    (OSUtils.defaultsStore.object(forKey: rawValue) as? String) ?? stringDefaultValue
  }
}

// MARK: - TextPrefsActionProxy

/// 字串偏好（候選鍵 combo box）之寫回代理：先寫可注入之 `OSUtils.defaultsStore`，
/// 再轉送既有 target/action。外部改寫（偏好按鈕、JSON 匯入）以通知被動同步。
final class TextPrefsActionProxy: NSObject {
  // MARK: Lifecycle

  init(
    userDef: UserDef,
    originalTarget: AnyObject?,
    originalAction: Selector?,
    comboBox: AKComboBox
  ) {
    self.userDef = userDef
    self.originalTarget = originalTarget
    self.originalAction = originalAction
    self.comboBox = comboBox
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(defaultsDidChange(_:)),
      name: UserDefaults.didChangeNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  // MARK: Internal

  @objc
  func defaultsDidChange(_: Notification) {
    comboBox?.stringValue = userDef.stringValueFromDefaultsStore()
  }

  @objc
  func commit(_ sender: NSControl) {
    guard let comboBox = sender as? AKComboBox else { return }
    OSUtils.defaultsStore.set(comboBox.stringValue, forKey: userDef.rawValue)
    if let originalAction {
      NSApp.sendAction(originalAction, to: originalTarget, from: sender)
    }
  }

  // MARK: Private

  private let userDef: UserDef
  private weak var originalTarget: AnyObject?
  private let originalAction: Selector?
  private weak var comboBox: AKComboBox?
}

// MARK: - PopupPrefsActionProxy

/// 下拉選單之偏好寫回代理：自繪控制項只回報選取，寫回與外部同步由本代理負責。
///
/// 何以不用 `NSUserDefaultsController` 之 `selectedTag`／`selectedObject` 繫結：那兩個繫結
/// 係 `NSPopUpButton` 專屬之私有行為，自訂 `NSControl` 即使 `exposeBinding` 亦只收得到
/// 「控制器 → 控制項」之單向更新（實測），故改以 target/action 自行接線。
///
/// 外部改寫（偏好按鈕、JSON 匯入）則以 `UserDefaults.didChangeNotification` 之 selector 觀察同步。
final class PopupPrefsActionProxy: NSObject {
  // MARK: Lifecycle

  init(userDef: UserDef, objectMode: Bool, popup: AKPopUpButton) {
    self.userDef = userDef
    self.objectMode = objectMode
    self.popup = popup
    super.init()
    // 外部改寫（含同一視窗內之「直接設定」按鈕與 JSON 匯入）之被動同步。
    // 用 selector 式通知而非 KVO：後者須覆寫 `observeValue`，而 `MainActor.assumeIsolated`
    // 起於 macOS 10.15，會破壞 10.9 之可編性。
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(defaultsDidChange(_:)),
      name: UserDefaults.didChangeNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  // MARK: Internal

  @objc
  func defaultsDidChange(_: Notification) {
    guard let popup else { return }
    let value = OSUtils.defaultsStore.object(forKey: userDef.rawValue)
    if let item = item(matching: value) {
      popup.select(item)
    }
  }

  @objc
  func commit(_ sender: NSControl) {
    guard let popup = sender as? AKPopUpButton else { return }
    if objectMode {
      OSUtils.defaultsStore.set(popup.selectedObject, forKey: userDef.rawValue)
    } else {
      OSUtils.defaultsStore.set(popup.selectedTag(), forKey: userDef.rawValue)
    }
  }

  // MARK: Private

  private let userDef: UserDef
  private let objectMode: Bool
  private weak var popup: AKPopUpButton?

  private func item(matching value: Any?) -> NSMenuItem? {
    guard let menu = popup?.popupMenu else { return nil }
    if objectMode {
      let target = value as? String
      return menu.items.first {
        !$0.isSeparatorItem && ($0.representedObject as? String) == target
      }
    }
    let number = value as? NSNumber
    let target = number?.intValue ?? (value as? Int)
    return menu.items.first { !$0.isSeparatorItem && $0.tag == target }
  }
}

// MARK: - ParserSlotActionProxy

/// 供三個排列槽之下拉選單用的動作代理：與「直接設定」之按鈕呼叫同一個 setter。
///
/// 之所以不沿用 `NSUserDefaultsController` 之繫結：那條路只寫 `UserDefaults`，不會走
/// `PrefMgr.keyboardParser` 之分流（槽位＋`pinyinTypingEnabled` 等閘門），故與按鈕之效果
/// 不一致——那正是「下拉選單失效、按鈕卻有效」的由來（P364）。
final class ParserSlotActionProxy: NSObject {
  @objc
  func apply(_ sender: NSControl) {
    guard let sender = sender as? AKPopUpButton else { return }
    let raw = sender.selectedTag()
    PrefMgr.shared.keyboardParser = raw
    // 與「直接設定」之按鈕同步調：排列定了，客體之鍵盤佈局亦須跟著走（P364）。
    if let parser = KeyboardParser(rawValue: raw),
       let layout = UserDef.resolvedScreenKeyboardLayout(for: parser) {
      PrefMgr.shared.basicKeyboardLayout = layout
    }
  }
}
