// (c) 2026 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import AppKit

// MARK: - CtlDOTFDiagnosticsWindow

/// 由 DOTF 設定頁按鈕呼叫的診斷視窗；預設不出現，僅在叫出後每 0.5 秒刷新最近事件狀態。
final class CtlDOTFDiagnosticsWindow: NSWindowController, NSWindowDelegate {
  static var shared: CtlDOTFDiagnosticsWindow?

  override func close() {
    autoreleasepool {
      (window as? FrmDOTFDiagnosticsWindow)?.stopUpdating()
      window?.delegate = nil
      window?.contentView = nil
      super.close()
      Self.shared = nil
    }
  }

  static func show() {
    autoreleasepool {
      if shared == nil { Self.shared = .init(window: FrmDOTFDiagnosticsWindow()) }
      guard let shared = Self.shared,
            let window = shared.window as? FrmDOTFDiagnosticsWindow else { return }
      shared.window = window
      window.delegate = shared
      window.setPosition(vertical: .bottom, horizontal: .right, padding: 20)
      window.orderFrontRegardless()
      window.level = .statusBar
      window.startUpdating()
      shared.showWindow(shared)
      NSApp.popup()
    }
  }

  func windowWillClose(_: Notification) {
    (window as? FrmDOTFDiagnosticsWindow)?.stopUpdating()
    window?.delegate = nil
    window?.contentView = nil
    Self.shared = nil
  }
}

// MARK: - FrmDOTFDiagnosticsWindow

final class FrmDOTFDiagnosticsWindow: NSWindow {
  // MARK: Lifecycle

  init() {
    super.init(
      contentRect: CGRect(x: 196, y: 196, width: 560, height: 460),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: true
    )
    setupUI()
  }

  // MARK: Internal

  lazy var resultView = NSTextView()
  lazy var scrollView = NSScrollView()
  lazy var clipView = NSClipView()
  lazy var content = NSView()

  func startUpdating() {
    refreshNow()
    guard refreshTimer == nil else { return }
    let timer = Timer(
      timeInterval: 0.5,
      target: self,
      selector: #selector(refreshNow),
      userInfo: nil,
      repeats: true
    )
    RunLoop.main.add(timer, forMode: .common)
    refreshTimer = timer
  }

  func stopUpdating() {
    refreshTimer?.invalidate()
    refreshTimer = nil
  }

  @objc
  func refreshNow() {
    let runtime = LXAssembly.RerankRuntime.shared
    let snapshot = InputSession.current?.rerankCoordinator?.diagnosticsSnapshot()
      ?? LXAssembly.RerankDiagnosticsSnapshot.inactive(
        isEnabled: runtime.isEnabled,
        isPrepared: runtime.isPrepared,
        candidateLimit: runtime.candidateLimit
      )
    resultView.string = DOTFDiagnosticsFormatter.render(snapshot: snapshot)
  }

  // MARK: Private

  private var refreshTimer: Timer?

  private func setupUI() {
    contentView = content
    allowsToolTipsWhenApplicationIsInactive = false
    isReleasedWhenClosed = false
    title = "i18n:settings.externalReranker.diagnostics.title".i18n

    content.addSubview(scrollView)
    scrollView.autoresizingMask = [.width, .height]
    scrollView.borderType = .noBorder
    scrollView.frame = CGRect(x: 0, y: 0, width: 560, height: 460)
    scrollView.hasHorizontalScroller = false
    scrollView.hasVerticalScroller = true
    scrollView.verticalLineScroll = 12
    scrollView.verticalPageScroll = 12

    clipView.documentView = resultView
    clipView.autoresizingMask = [.width, .height]
    clipView.drawsBackground = false
    clipView.frame = CGRect(x: 0, y: 0, width: 560, height: 460)

    resultView.autoresizingMask = [.width, .height]
    resultView.backgroundColor = NSColor.textBackgroundColor
    resultView.frame = CGRect(x: 0, y: 0, width: 560, height: 460)
    resultView.importsGraphics = false
    resultView.insertionPointColor = NSColor.textColor
    resultView.isEditable = false
    resultView.isRichText = false
    resultView.isSelectable = true
    resultView.isVerticallyResizable = true
    resultView.maxSize = CGSize(width: 560, height: 10_000_000)
    resultView.minSize = CGSize(width: 560, height: 460)
    resultView.textContainerInset = CGSize(width: 12, height: 12)
    resultView.textColor = NSColor.textColor
    resultView.wantsLayer = true
    resultView.font = NSFont.userFixedPitchFont(ofSize: 12) ?? NSFont.systemFont(ofSize: 12)

    scrollView.contentView = clipView
  }
}

// MARK: - DOTFDiagnosticsFormatter

enum DOTFDiagnosticsFormatter {
  // MARK: Internal

  static func render(
    snapshot: LXAssembly.RerankDiagnosticsSnapshot,
    localize: (String) -> String = { $0.i18n }
  )
    -> String {
    func section(_ name: String) -> String {
      localize("i18n:settings.externalReranker.diagnostics.\(name)")
    }
    func number(_ value: Double?) -> String {
      guard let value else { return "—" }
      return String(format: "%.3f", value)
    }
    var lines = [String]()
    lines.append(section("intro"))
    lines.append("")
    lines.append("## \(section("status"))")
    lines
      .append("enabled=\(snapshot.isEnabled) prepared=\(snapshot.isPrepared) candidateLimit=\(snapshot.candidateLimit)")
    lines.append("client=\(snapshot.clientBundleIdentifier ?? "—") diagnosticMode=\(snapshot.isDiagnosticMode)")
    lines.append("lastOutcome=\(snapshot.lastOutcome.map(describe) ?? "—")")
    lines.append("lastEvaluatedGeneration=\(snapshot.lastEvaluatedGeneration.map(String.init) ?? "—")")
    lines.append("lastLatencyMilliseconds=\(number(snapshot.lastLatencyMilliseconds))")
    lines
      .append(
        "scheduled=\(snapshot.scheduledCount) completed=\(snapshot.completedCount) staleDropCount=\(snapshot.staleDropCount)"
      )
    lines.append("")
    lines.append("## \(section("counters"))")
    let counters = snapshot.counters
    lines.append(
      "applied=\(counters.applied) diagnosed=\(counters.diagnosed) "
        + "disabled=\(counters.disabled) noEligibleCandidates=\(counters.noEligibleCandidates) "
        + "skippedByTau=\(counters.skippedByTau) failed=\(counters.failed) "
        + "timeout=\(counters.timeout) staleDropped=\(counters.staleDropped)"
    )
    lines.append("")
    lines.append("## \(section("latency"))")
    let latency = snapshot.latency
    lines.append("samples=\(latency.sampleCount) maxSamples=\(latency.maxSamples)")
    lines.append(
      "p50=\(number(latency.p50Milliseconds))ms p95=\(number(latency.p95Milliseconds))ms "
        + "min=\(number(latency.minMilliseconds))ms max=\(number(latency.maxMilliseconds))ms "
        + "mean=\(number(latency.meanMilliseconds))ms"
    )
    lines.append("")
    lines.append("## \(section("circuitBreaker"))")
    lines.append("state=\(snapshot.circuitBreakerState) sampleCount=\(snapshot.circuitBreakerSampleCount)")
    lines.append(
      "timeoutRate=\(number(snapshot.circuitBreakerTimeoutRate)) "
        + "overrideRate=\(number(snapshot.circuitBreakerOverrideRate))"
    )
    lines.append("")
    lines.append("## \(section("lastDiagnostics"))")
    if snapshot.lastDiagnostics.isEmpty {
      lines.append(section("noDiagnostics"))
    } else {
      for (index, segment) in snapshot.lastDiagnostics.enumerated() {
        lines.append(
          "#\(index) keyRange=\(segment.keyRange.lowerBound)..<\(segment.keyRange.upperBound) "
            + "candidates=\(segment.candidateCount) selected=\(segment.selectedIndex)/\(segment.candidateCount) "
            + "text=\"\(segment.selectedText)\" baseline=\"\(segment.baselineText)\""
        )
        lines.append(
          "   dp=\(formatScores(segment.dpScores)) model=\(formatScores(segment.modelScores)) "
            + "fused=\(formatScores(segment.fusedScores)) fusedGap=\(number(segment.fusedGap))"
        )
        lines.append(
          "   skippedByTau=\(segment.skippedByTau) skipReason=\(describe(segment.skipReason)) "
            + "failure=\(segment.failure.map(describe) ?? "none")"
        )
      }
    }
    lines.append("")
    lines.append("## \(section("recentEvents"))")
    if snapshot.recentEvents.isEmpty {
      lines.append(section("noEvents"))
    } else {
      let formatter = DateFormatter()
      formatter.dateFormat = "HH:mm:ss"
      for event in snapshot.recentEvents {
        lines.append(
          "#\(event.sequence) \(formatter.string(from: event.timestamp)) "
            + "gen=\(event.generation.map(String.init) ?? "—") "
            + "kind=\(describe(event.kind)) "
            + "latency=\(number(event.latencyMilliseconds))ms segments=\(event.segmentCount)"
        )
      }
    }
    return lines.joined(separator: "\n")
  }

  // MARK: Private

  private static func formatScores(_ scores: [Double]?) -> String {
    guard let scores else { return "—" }
    return "[" + scores.map { String(format: "%.3f", $0) }.joined(separator: ", ") + "]"
  }

  private static func describe(_ outcome: LXAssembly.RerankOutcome) -> String {
    switch outcome {
    case let .applied(selected): return "applied(selected: \(selected))"
    case let .diagnosed(selected): return "diagnosed(selected: \(selected))"
    case .disabled: return "disabled"
    case .noEligibleCandidates: return "noEligibleCandidates"
    case .skippedByTau: return "skippedByTau"
    case let .failed(failure): return "failed(\(describe(failure)))"
    }
  }

  private static func describe(_ failure: LXAssembly.RerankFailure) -> String {
    switch failure {
    case .unavailable: return "unavailable"
    case .notPrepared: return "notPrepared"
    case .timeout: return "timeout"
    case .conversionUnavailable: return "conversionUnavailable"
    case .invalidOutput: return "invalidOutput"
    case .staleGeneration: return "staleGeneration"
    case .rejected: return "rejected"
    case let .other(message): return "other(\(message))"
    }
  }

  private static func describe(_ reason: LXAssembly.RerankSkipReason) -> String {
    switch reason {
    case .none:
      return "none"
    case let .tau(gap, threshold):
      return "tau(gap: \(String(format: "%.3f", gap)), threshold: \(String(format: "%.3f", threshold)))"
    case .syllableCountOutOfRange:
      return "syllableCountOutOfRange"
    case .tooManyCandidates:
      return "tooManyCandidates"
    case let .insufficientCandidates(count):
      return "insufficientCandidates(count: \(count))"
    case let .degenerateModelScores(spread):
      return "degenerateModelScores(spread: \(String(format: "%.3f", spread)))"
    case let .modelMarginNotMet(gap, threshold):
      return "modelMarginNotMet(gap: \(String(format: "%.3f", gap)), threshold: \(String(format: "%.3f", threshold)))"
    }
  }

  private static func describe(_ kind: LXAssembly.RerankEventKind) -> String {
    switch kind {
    case let .completed(outcome): return "completed(\(describe(outcome)))"
    case .staleDropped: return "staleDropped"
    case .commitBarrierTimeout: return "commitBarrierTimeout"
    }
  }
}
