// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

extension SettingsPanesCocoa.About {
  public static let copyrightLabel = Bundle.main
    .localizedInfoDictionary?["NSHumanReadableCopyright"] as? String ?? "BAD_COPYRIGHT_LABEL"
  public static let eulaContent = Bundle.main
    .localizedInfoDictionary?["CFEULAContent"] as? String ?? "BAD_EULA_CONTENT"
}

// MARK: - SettingsPanesCocoa.About

extension SettingsPanesCocoa {
  public final class About: NSViewController {
    // MARK: Public

    override public func loadView() {
      view = body ?? .init()
      (view as? NSStackView)?.alignment = .centerX
      _ = view.makeSimpleConstraint(.width, relation: .equal, value: windowWidth)
    }

    // MARK: Internal

    let imgWidth: CGFloat = 63
    /// 底列按鈕欄之固定寬（兩顆鈕同寬）。原 114，依事主指示再加寬 15% 並取整：114 × 1.15 ＝ 131.1 ⇒ 131。
    let buttonColumnWidth: CGFloat = 131
    /// 各橫列之欄距。**顯式給定**：`Array.stack` 在 10.10 以下會把預設間距減 1，兩端將不一致、
    /// 橫向總寬也就湊不齊 `contentWidth`。
    let rowColumnGap: CGFloat = 8

    var windowWidth: CGFloat { SettingsPanesCocoa.windowWidth }
    var contentWidth: CGFloat { SettingsPanesCocoa.contentWidth }
    /// 文字欄可用寬：`contentWidth` − banner(63) − 欄距(8)，與 banner 之和恰為 `contentWidth`。
    /// 舊制多扣 4pt 緩衝（`- 12`）：現代系統之 `equalSpacing` 會把這 4pt 補進欄距、右緣看起來仍齊；
    /// 10.9 之 `hasEqualSpacing` 則整列靠左，EULA 容器因此短少 4pt（事主回報）。
    var textColumnWidth: CGFloat { contentWidth - imgWidth - rowColumnGap }
    /// 底列之聲明欄寬：`contentWidth` 扣掉按鈕欄與欄距，兩欄之和恰為 `contentWidth`。
    /// 舊制用 `contentWidth - 140` 且未釘死欄寬——標籤只取 `preferredMaxLayoutWidth`（換行上限），
    /// 實得寬度縮到文字自然寬（實測 202pt），餘裕全被 `NSStackView` 當成欄距：現代系統把鈕推到右緣、
    /// 左欄看起來極窄；10.9 則整列靠左、鈕不齊右（P391 事主回報）。
    var disclaimerWidth: CGFloat { contentWidth - buttonColumnWidth - rowColumnGap }

    var appNameAndVersionString: NSAttributedString {
      let strResult = NSMutableAttributedString(string: "i18n:aboutWindow.APP_NAME".i18n)
      strResult.addAttribute(
        .font,
        value: {
          if #available(macOS 10.11, *) {
            return NSFont.systemFont(ofSize: 12, weight: .bold)
          }
          return NSFont.boldSystemFont(ofSize: 12)
        }(),
        range: .init(location: 0, length: strResult.length)
      )
      let strVersion = NSMutableAttributedString(string: "\n\(versionString)")
      strVersion.addAttribute(
        .font,
        value: NSFont.systemFont(ofSize: 11),
        range: .init(location: 0, length: strVersion.length)
      )
      strResult.append(strVersion)
      strResult.addAttribute(
        .kern,
        value: 0,
        range: .init(location: 0, length: strResult.length)
      )
      return strResult
    }

    var body: NSView? {
      NSStackView.build(.vertical, insets: .new(all: 14)) {
        NSStackView.buildSection(width: contentWidth) {
          NSStackView.build(.horizontal, spacing: rowColumnGap) {
            bannerImage
            NSStackView.build(.vertical) {
              appNameAndVersionString.makeNSLabel(fixWidth: textColumnWidth)
              makeFormattedLabel(
                verbatim: "i18n:aboutWindow.DONATION_MESSAGE".i18n
                  + "\n"
                  + Self.copyrightLabel,
                size: 11,
                isBold: false, fixWidth: textColumnWidth
              )
              makeFormattedLabel(
                verbatim: "i18n:aboutWindow.DEV_CREW".i18n,
                size: 11,
                isBold: false, fixWidth: textColumnWidth
              )
              makeFormattedLabel(
                verbatim: "i18n:aboutWindow.LICENSE_TITLE".i18n,
                size: 11,
                isBold: false, fixWidth: textColumnWidth
              )
              eulaBox
            }
          }
          NSStackView.build(.horizontal, spacing: rowColumnGap) {
            NSStackView.build(.vertical) {
              "i18n:aboutWindow.DISCLAIMER_TEXT".makeNSLabel(
                descriptive: true, fixWidth: disclaimerWidth
              )
              NSView()
            }?
              .makeSimpleConstraint(.width, relation: .equal, value: disclaimerWidth)
            var verticalButtonStackSpacing: CGFloat? = 4
            if #unavailable(macOS 10.10) {
              verticalButtonStackSpacing = nil
            }
            NSStackView.build(.vertical, spacing: verticalButtonStackSpacing, width: buttonColumnWidth) {
              AKButton(
                "i18n:aboutWindow.WEBSITE_BUTTON",
                target: self, action: #selector(btnWebSiteAction(_:))
              )
              AKButton(
                "i18n:aboutWindow.BUGREPORT_BUTTON",
                target: self, action: #selector(btnBugReportAction(_:))
              )
              NSView()
            }
          }
        }?.boxed()
      }
    }

    var versionString: String {
      "v\(IMEApp.appMainVersionLabel.joined(separator: " Build ")) - \(IMEApp.appSignedDateLabel)"
    }

    var bannerImage: NSImageView {
      let maybeImg = NSImage(named: "AboutBanner")
      let imgIsNull = maybeImg == nil
      let img = maybeImg ?? .init(size: .init(width: 63, height: 310))
      let result = NSImageView()
      result.image = img
      _ = result.makeSimpleConstraint(.width, relation: .equal, value: 63)
      _ = result.makeSimpleConstraint(.height, relation: .equal, value: 310)
      if imgIsNull {
        result.wantsLayer = true
        result.layer?.backgroundColor = NSColor.black.cgColor
      }
      return result
    }

    var eulaBox: NSScrollView {
      let textView = NSTextView()
      let clipView = NSClipView()
      let scrollView = NSScrollView()
      textView.autoresizingMask = [.width, .height]
      textView.isEditable = false
      textView.isRichText = false
      textView.isSelectable = true
      textView.isVerticallyResizable = true
      textView.smartInsertDeleteEnabled = true
      textView.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      textView.string = Self.eulaContent
      clipView.documentView = textView
      clipView.autoresizingMask = [.width, .height]
      clipView.drawsBackground = false
      scrollView.contentView = clipView
      _ = scrollView.makeSimpleConstraint(
        .width, relation: .equal, value: textColumnWidth
      )
      scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      scrollView.hasVerticalScroller = true
      scrollView.hasHorizontalScroller = false
      scrollView.scrollerStyle = .legacy
      return scrollView
    }

    func makeFormattedLabel(
      verbatim: String,
      size: CGFloat = 12,
      isBold: Bool = false,
      fixWidth: CGFloat? = nil
    )
      -> NSLabelView {
      let attrStr = NSMutableAttributedString(string: verbatim)
      attrStr.addAttribute(
        .kern,
        value: 0,
        range: .init(location: 0, length: attrStr.length)
      )
      attrStr.addAttribute(
        .font,
        value: {
          guard isBold else { return NSFont.systemFont(ofSize: size) }
          if #available(macOS 10.11, *) {
            return NSFont.systemFont(ofSize: size, weight: .bold)
          }
          return NSFont.boldSystemFont(ofSize: size)
        }(),
        range: .init(location: 0, length: attrStr.length)
      )
      return attrStr.makeNSLabel(fixWidth: fixWidth)
    }

    @objc
    func btnWebSiteAction(_: NSControl) {
      if let url = URL(string: "https://vchewing.github.io/") {
        NSWorkspace.shared.open(url)
      }
    }

    @objc
    func btnBugReportAction(_: NSControl) {
      if let url = URL(string: "https://vchewing.github.io/BUGREPORT.html") {
        NSWorkspace.shared.open(url)
      }
    }
  }
}

// `#Preview` 是 SwiftUI 的巨集，展開需要 6.2 以上的巨集外掛（`@available` 擋不住展開）；
// 5.10 側編不到它，故整段圈進 compiler condition。
#if compiler(>=6.2)
  @available(macOS 14.0, *)
  #Preview(traits: .fixedLayout(width: 600, height: 768)) {
    SettingsPanesCocoa.About()
  }
#endif
