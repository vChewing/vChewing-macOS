// (c) 2022 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit
// AKButton 由 Shared_DarwinImpl 之 `@_exported import AppKitCrafted` 轉出。

/// 與 `AKFileDragRetrieverButton` 同 API，但改以 `AKButton` 自繪外框（P387）。
final class AKFileDragRetrieverButton: AKButton {
  // MARK: Lifecycle

  convenience init(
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

  init(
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

  // MARK: Internal

  var postDragHandler: ((URL) -> ()) = { url in
    NSSound.beep()
    print(url.description)
  }

  var allowedTypes: [String] = ["txt"]
  /// 允許拖放資料夾。部分選擇器（如 manifest 所在資料夾）需要此選項。
  var allowsDirectories = false
  /// 允許拖放可執行的二進位檔案。App 選擇器需要此選項，因為其允許項目包含 app bundle 內的執行檔。
  var allowsExecutableFiles = false
  /// 允許拖放任意檔案（仍不接受資料夾，除非 `allowsDirectories` 為真）。
  var allowsAnyFile = false

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    checkExtension(sender) ? .copy : NSDragOperation()
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let pasteboard = sender.draggingPasteboard.propertyList(
      forType: NSPasteboard.PasteboardType.kNSFilenamesPboardType
    ) as? [String], let path = pasteboard.first else {
      print("failure")
      return false
    }
    postDragHandler(URL(fileURLWithPath: path))
    return true
  }

  // MARK: Private

  private func checkExtension(_ drag: NSDraggingInfo) -> Bool {
    guard let pasteboard = drag.draggingPasteboard.propertyList(
      forType: NSPasteboard.PasteboardType.kNSFilenamesPboardType
    ) as? [String], let path = pasteboard.first else {
      return false
    }
    let url = URL(fileURLWithPath: path)
    if allowedTypes.contains(where: { $0.lowercased() == url.pathExtension.lowercased() }) {
      return true
    }
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
      return false
    }
    if isDirectory.boolValue {
      return allowsDirectories
    }
    if allowsAnyFile { return true }
    guard allowsExecutableFiles else { return false }
    return FileManager.default.isExecutableFile(atPath: path)
  }
}
