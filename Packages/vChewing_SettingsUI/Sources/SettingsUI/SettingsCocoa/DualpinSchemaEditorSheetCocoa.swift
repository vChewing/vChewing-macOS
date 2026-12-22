// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
import Arimitsu

// MARK: - DualpinSheetWindow

/// sheet 視窗：Esc 走 `cancelOperation`，由控制器統一收束。
private final class DualpinSheetWindow: NSWindow {
  var onCancel: (() -> ())?

  override func cancelOperation(_: Any?) {
    onCancel?()
  }
}

// MARK: - DualpinSheetClipContainerView

/// 翻轉座標之捲動文件容器，令編輯器自頂端開始排列。
private final class DualpinSheetClipContainerView: NSView {
  override var isFlipped: Bool { true }
}

// MARK: - DualpinSchemaEditorSheetCocoa

/// 雙拼方案編輯器之 sheet（AppKit 版）。
///
/// 上方為可捲動之編輯器內容，下方固定 pane 以 `AKManualStackView` 手排：
/// 左側狀態文字、右側「存檔」「匯出方案檔…」「還原」「關閉」四鈕（trailing-aligned）。
internal final class DualpinSchemaEditorSheetCocoa: NSWindowController, NSWindowDelegate {
  // MARK: Lifecycle

  init(onChange: (() -> ())? = nil) {
    self.onChange = onChange
    self.editor = DualpinSchemaEditorCocoa(width: Self.editorWidth)
    self.sheetStatusLabel = NSAttributedString(string: "").makeNSLabel()
    self.saveButton = AKButton(
      verbatim: DualpinEditorText.save,
      target: nil,
      action: nil
    )
    self.exportButton = AKButton(
      verbatim: DualpinEditorText.export,
      target: nil,
      action: nil
    )
    self.revertButton = AKButton(
      verbatim: DualpinEditorText.revert,
      target: nil,
      action: nil
    )
    self.closeButton = AKButton(
      verbatim: DualpinEditorText.close,
      target: nil,
      action: nil
    )
    let sheet = DualpinSheetWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.sheetHeight),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    super.init(window: sheet)
    sheet.title = DualpinEditorText.sheetTitle
    sheet.isReleasedWhenClosed = false
    sheet.delegate = self
    sheet.onCancel = { [weak self] in self?.dismissSheet() }
    saveButton.target = self
    saveButton.action = #selector(saveClicked(_:))
    exportButton.target = self
    exportButton.action = #selector(exportClicked(_:))
    revertButton.target = self
    revertButton.action = #selector(revertClicked(_:))
    closeButton.target = self
    closeButton.action = #selector(closeClicked(_:))
    sheet.contentView = buildContentView()
    editor.onValidationChange = { [weak self] report in
      self?.saveButton.isEnabled = report.isUsable
      self?.exportButton.isEnabled = report.isUsable
    }
    editor.onStatusChange = { [weak self] text in
      self?.updateStatus(text)
    }
    editor.onSaveSuccess = { [weak self] in
      self?.dismissSheet()
    }
    editor.onChange = onChange
    editor.reloadFromPreferences()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported.")
  }

  // MARK: Internal

  func present(from parent: NSWindow, completion: @escaping () -> () = {}) {
    onFinish = completion
    guard let sheetWindow = window else {
      finish()
      return
    }
    parent.beginSheet(sheetWindow) { [weak self] _ in
      sheetWindow.orderOut(nil)
      self?.finish()
    }
  }

  func windowShouldClose(_: NSWindow) -> Bool {
    dismissSheet()
    return false
  }

  // MARK: Private

  private static let sheetWidth: CGFloat = 700
  private static let sheetHeight: CGFloat = 560
  private static let editorWidth: CGFloat = 640
  private static let contentHorizontalPadding: CGFloat = 20
  private static let contentVerticalPadding: CGFloat = 16
  private static let footerRowHeight: CGFloat = 44
  private static let footerHeight: CGFloat = 45

  private let editor: DualpinSchemaEditorCocoa
  private let sheetStatusLabel: NSLabelView
  private let saveButton: AKButton
  private let exportButton: AKButton
  private let revertButton: AKButton
  private let closeButton: AKButton
  private let onChange: (() -> ())?
  private var onFinish: (() -> ())?

  private var secondaryLabelColor: NSColor {
    if #available(macOS 10.10, *) { return .secondaryLabelColor }
    return .gray
  }

  private func finish() {
    let callback = onFinish
    onFinish = nil
    callback?()
  }

  private func dismissSheet() {
    guard let sheetWindow = window else {
      finish()
      return
    }
    if let parent = sheetWindow.sheetParent {
      parent.endSheet(sheetWindow)
    } else {
      sheetWindow.close()
    }
  }

  private func buildContentView() -> NSView {
    let root = NSView(
      frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.sheetHeight)
    )
    root.autoresizesSubviews = true

    let scrollHeight = Self.sheetHeight - Self.footerHeight
    let scrollView = NSScrollView(
      frame: NSRect(x: 0, y: Self.footerHeight, width: Self.sheetWidth, height: scrollHeight)
    )
    scrollView.autoresizingMask = [.width, .height]
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.scrollerStyle = .legacy

    let docView = DualpinSheetClipContainerView()
    docView.translatesAutoresizingMaskIntoConstraints = false
    docView.addSubview(editor)
    editor.translatesAutoresizingMaskIntoConstraints = false
    docView.addConstraints([
      NSLayoutConstraint(
        item: editor, attribute: .top, relatedBy: .equal,
        toItem: docView, attribute: .top, multiplier: 1,
        constant: Self.contentVerticalPadding
      ),
      NSLayoutConstraint(
        item: editor, attribute: .leading, relatedBy: .equal,
        toItem: docView, attribute: .leading, multiplier: 1,
        constant: Self.contentHorizontalPadding
      ),
      NSLayoutConstraint(
        item: editor, attribute: .trailing, relatedBy: .equal,
        toItem: docView, attribute: .trailing, multiplier: 1,
        constant: -Self.contentHorizontalPadding
      ),
      NSLayoutConstraint(
        item: editor, attribute: .bottom, relatedBy: .equal,
        toItem: docView, attribute: .bottom, multiplier: 1,
        constant: -Self.contentVerticalPadding
      ),
    ])
    scrollView.documentView = docView
    scrollView.contentView.scroll(to: .zero)
    scrollView.reflectScrolledClipView(scrollView.contentView)
    root.addSubview(scrollView)

    let footer = buildFooter()
    root.addSubview(footer)
    return root
  }

  private func buildFooter() -> AKManualStackView {
    let divider = NSView(frame: NSRect(x: 0, y: 0, width: Self.sheetWidth, height: 1))
    divider.wantsLayer = true
    divider.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor

    let row = AKManualStackView(
      .horizontal,
      spacing: 8,
      insets: .new(all: 0, left: Self.contentHorizontalPadding, right: Self.contentHorizontalPadding)
    )
    row.crossAlignment = .center
    row.addArrangedSubview(
      sheetStatusLabel,
      size: NSSize(width: 0, height: 16),
      flexible: true
    )
    [saveButton, exportButton, revertButton, closeButton].forEach { button in
      let size = button.intrinsicContentSize
      row.addArrangedSubview(
        button,
        size: NSSize(width: ceil(max(size.width, 1)), height: 22)
      )
    }
    let rowHeight = Self.footerHeight - 1
    row.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: rowHeight)

    let footer = AKManualStackView(.vertical, spacing: 0)
    footer.crossAlignment = .fill
    footer.addArrangedSubview(
      divider,
      size: NSSize(width: Self.sheetWidth, height: 1)
    )
    footer.addArrangedSubview(
      row,
      size: NSSize(width: Self.sheetWidth, height: rowHeight)
    )
    footer.frame = NSRect(x: 0, y: 0, width: Self.sheetWidth, height: Self.footerHeight)
    return footer
  }

  private func updateStatus(_ text: String?) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let attr = NSMutableAttributedString(string: text ?? "")
    attr.addAttribute(
      .paragraphStyle,
      value: paragraph,
      range: NSRange(location: 0, length: attr.length)
    )
    sheetStatusLabel.attributedStringValue = attr
    sheetStatusLabel.textColor = secondaryLabelColor
    sheetStatusLabel.needsDisplay = true
  }

  @objc
  private func saveClicked(_: Any?) {
    editor.saveDraft()
  }

  @objc
  private func exportClicked(_: Any?) {
    editor.exportSchema()
  }

  @objc
  private func revertClicked(_: Any?) {
    editor.revertDraft()
  }

  @objc
  private func closeClicked(_: Any?) {
    dismissSheet()
  }
}
