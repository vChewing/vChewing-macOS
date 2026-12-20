// (c) 2022 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Dispatch
import Foundation
import Homa
import LexiconAssembly
import Shared
import TrieKit

// MARK: - Usage

let usage = """
vanguard-bench —— 以外部辭典驅動真 InputSession，量測每次按鍵之耗時。

用法：
  swift run VanguardBench --textmap <path> [選項]

必要參數：
  --textmap <path>   `.txtMap` 辭典檔之路徑（本倉不捆原廠核心辭典，須自外部傳入）。

選項：
  --keys <string>    按鍵序列；每字元即一次 keyDown，`\\n` 為 Enter（預設 `su3\\n`）。
  --count <int>      序列重複次數（預設 100）。
  --warmup <int>     暖機輪數（預設 10；不計入統計）。
  --reset            每輪開始前清空組字狀態（否則第二輪起會量到「狀態飽和後」的低成本）。
  --load-only        只載入辭典並印出載入耗時，不驅動按鍵。
  --eval-corpus <path>  逐案量 N-best 覆蓋率（JSON 語料；`sample` 用內附樣本；不連網）。
  --eval-limit <int>    候選上限（預設 8）。
  --eval-source <name>  候選來源：`nbest`（預設）或 `eligible`（重排候選池）。
  --eval-tau <double>   以「首選與次選分差 ≥ tau」標記 wouldSkip。
  --eval-out <path>     把量測報告寫成 JSON（僅本機檔案）。
  --eval-dump-candidates  把每個候選逐行寫到標準錯誤（除錯用）。
  --trusted          略過 VALUES 逐行驗證（量載入成本用；受測辭典預設嚴格）。
  --fallback <path>  基底（內建）核心辭典；`--textmap` 作為副廠核心辭典疊加其上
                     （模擬 app 之內建＋副廠雙辭典）。
  --query <keys>     只量同一組讀音之冷、熱查詢耗時（以 `-` 分隔多個讀音）。
  --trie-query <keys> 只量 trie 之冷查詢（以 `-` 分隔多個讀音；逐一列各 entry type）。
  --query-alt <v1,v2,…> 只量「單一讀音位置之多個替代」之冷、熱查詢。
  --delay <seconds>  執行前先等待（供外部取樣器掛上）。
  --defaults K=V     以行程級偏好注入一組鍵值；可重複。值先試 bool、次試 int、皆非則字串。
                     用途：量測須切換偏好之功能（如 CNS 模式、狂打）時無須改動生產碼。
  --json             以 JSON 輸出（便於腳本解析）。
  --help             顯示本說明。

輸出：
  單行 `[bench] …`（或 `--json` 之 JSON 物件）至標準輸出；錯誤至標準錯誤，退出碼 2（用法／
  檔案問題）或 3（辭典或引擎問題）。
"""

/// 把換行等控制字元轉成可單行輸出之形式（遞交內容可能含換行）。
func escape(_ text: String) -> String {
  text
    .replacingOccurrences(of: "\n", with: "<CR>")
    .replacingOccurrences(of: "\t", with: "<TAB>")
}

// MARK: - Options

struct Options {
  var textMapPath: String = ""
  var keys: String = "su3\n"
  var count: Int = 100
  var warmup: Int = 10
  var resetEachRound: Bool = false
  var loadOnly: Bool = false
  var validateValues: Bool = true
  var fallbackTextMapPath: String?
  var queryProbe: String?
  var trieQueryProbe: [String] = []
  var queryAltProbe: [String] = []
  var delay: Double = 0
  var defaults: [(key: String, value: String)] = []
  var evalCorpusPath: String?
  var evalLimit: Int = 8
  var evalSource: RerankEvalCandidateSource = .nBest
  var evalTau: Double?
  var evalOutPath: String?
  var evalDumpCandidates: Bool = false
  var json: Bool = false
}

func parse(_ arguments: [String]) -> Options? {
  var options = Options()
  var index = 0
  while index < arguments.count {
    let argument = arguments[index]
    func value() -> String? {
      guard index + 1 < arguments.count else { return nil }
      index += 1
      return arguments[index]
    }
    switch argument {
    case "--help", "-h":
      print(usage)
      exit(0)
    case "--textmap":
      guard let raw = value() else { return nil }
      options.textMapPath = raw
    case "--keys":
      guard let raw = value() else { return nil }
      options.keys = raw.replacingOccurrences(of: "\\n", with: "\n")
    case "--count":
      guard let raw = value(), let number = Int(raw), number > 0 else { return nil }
      options.count = number
    case "--warmup":
      guard let raw = value(), let number = Int(raw), number >= 0 else { return nil }
      options.warmup = number
    case "--reset":
      options.resetEachRound = true
    case "--load-only":
      options.loadOnly = true
    case "--trusted":
      options.validateValues = false
    case "--fallback":
      guard let raw = value() else { return nil }
      options.fallbackTextMapPath = raw
    case "--query":
      guard let raw = value() else { return nil }
      options.queryProbe = raw
    case "--trie-query":
      guard let raw = value() else { return nil }
      options.trieQueryProbe = raw.split(separator: "-").map(String.init)
    case "--query-alt":
      guard let raw = value() else { return nil }
      options.queryAltProbe = raw.split(separator: ",").map(String.init)
    case "--delay":
      guard let raw = value(), let seconds = Double(raw) else { return nil }
      options.delay = seconds
    case "--defaults":
      guard let raw = value(), let separator = raw.firstIndex(of: "=") else { return nil }
      let key = String(raw[raw.startIndex ..< separator])
      let setting = String(raw[raw.index(after: separator)...])
      guard !key.isEmpty else { return nil }
      options.defaults.append((key: key, value: setting))
    case "--eval-corpus":
      guard let raw = value() else { return nil }
      options.evalCorpusPath = raw
    case "--eval-limit":
      guard let raw = value(), let number = Int(raw), number > 0 else { return nil }
      options.evalLimit = number
    case "--eval-source":
      guard let raw = value(), let source = RerankEvalCandidateSource(rawValue: raw) else {
        return nil
      }
      options.evalSource = source
    case "--eval-dump-candidates":
      options.evalDumpCandidates = true
    case "--eval-tau":
      guard let raw = value(), let number = Double(raw) else { return nil }
      options.evalTau = number
    case "--eval-out":
      guard let raw = value() else { return nil }
      options.evalOutPath = raw
    case "--json":
      options.json = true
    default:
      return nil
    }
    index += 1
  }
  guard !options.textMapPath.isEmpty else { return nil }
  return options
}

// MARK: - Main

guard let options = parse(Array(CommandLine.arguments.dropFirst())) else {
  FileHandle.standardError.write(Data("參數有誤。\n\n\(usage)\n".utf8))
  exit(2)
}

/// 把 `--defaults` 之鍵值寫進行程級偏好容器。
///
/// `OSUtils.defaultsStore` 之生產值即 `UserDefaults.standard`，故寫入此處即等於使用者偏好
/// 之行程內注入。bool／int 者以原生型別寫入，其餘以字串寫入（`AppProperty` 之解析器負責轉型）。
func applyDefaults(_ defaults: [(key: String, value: String)]) {
  for entry in defaults {
    if entry.value == "true" || entry.value == "false" {
      UserDefaults.standard.set(entry.value == "true", forKey: entry.key)
    } else if let number = Int(entry.value) {
      UserDefaults.standard.set(number, forKey: entry.key)
    } else {
      UserDefaults.standard.set(entry.value, forKey: entry.key)
    }
  }
}

applyDefaults(options.defaults)

// 對照量測：經 Homa 之公開診斷旗標停用前文過濾（Homa 本體不依賴 Foundation）。
if ProcessInfo.processInfo.environment["HOMA_DISABLE_CONTEXT_FILTER"] == "1" {
  Homa.Assembler.isContextFilterDisabledForTesting = true
}

if let raw = ProcessInfo.processInfo.environment["FURIOUS_PER_KEY_ENTRY_LIMIT"],
   let value = Int(raw) {
  LXAssembly.FuriousCopilotLimits.perKeyEntryLimitOverride = value
}

let loadStarted = DispatchTime.now().uptimeNanoseconds
if let failure = BenchRunner.prepare(
  textMapPath: options.textMapPath,
  fallbackTextMapPath: options.fallbackTextMapPath,
  validateValues: options.validateValues
) {
  FileHandle.standardError.write(Data("\(failure)\n".utf8))
  exit(3)
}

let loadElapsedMs = Double(DispatchTime.now().uptimeNanoseconds - loadStarted) / 1e6
if options.delay > 0 { Thread.sleep(forTimeInterval: options.delay) }
if !options.queryAltProbe.isEmpty {
  guard let lm = BenchRunner.currentLMForProbe else {
    FileHandle.standardError.write(Data("替代讀音探針：會話未就緒。\n".utf8))
    exit(3)
  }
  let keyArray: [Homa.PossibleKey] = [.multipleKeys(options.queryAltProbe)]
  let coldStart = DispatchTime.now().uptimeNanoseconds
  let cold = lm.lxQuerier.grams(for: keyArray)
  let coldEnd = DispatchTime.now().uptimeNanoseconds
  let warmStart = DispatchTime.now().uptimeNanoseconds
  let warm = lm.lxQuerier.grams(for: keyArray)
  let warmEnd = DispatchTime.now().uptimeNanoseconds
  print(String(
    format: "[query-alt] alts=%@ n=%d cold=%.2fms warm=%.2fms",
    options.queryAltProbe.joined(separator: "&"), cold.count,
    Double(coldEnd - coldStart) / 1e6, Double(warmEnd - warmStart) / 1e6
  ))
  _ = warm
  exit(0)
}

if !options.trieQueryProbe.isEmpty {
  guard let trie = BenchRunner.trieForProbe else {
    FileHandle.standardError.write(Data("Trie 探針：辭典未就緒。\n".utf8))
    exit(3)
  }
  for typeRaw in [5, 6, 7, 8, 9, 10, 11] {
    let start = DispatchTime.now().uptimeNanoseconds
    let nodes = trie.getNodes(
      keyArray: options.trieQueryProbe,
      filterType: .init(rawValue: Int32(typeRaw)),
      partiallyMatch: false,
      longerSegment: false
    )
    let end = DispatchTime.now().uptimeNanoseconds
    let entryCount = nodes.reduce(0) { $0 + $1.entries.count }
    print(String(
      format: "[trie] type=%d nodes=%d entries=%d cold=%.2fms",
      typeRaw, nodes.count, entryCount, Double(end - start) / 1e6
    ))
  }
  exit(0)
}

if let reading = options.queryProbe, !options.loadOnly {
  guard let lm = BenchRunner.currentLMForProbe else {
    FileHandle.standardError.write(Data("查詢探針：會話未就緒。\n".utf8))
    exit(3)
  }
  let keyArray = reading.split(separator: "-").map { Homa.PossibleKey.singleKey(String($0)) }
  let coldStart = DispatchTime.now().uptimeNanoseconds
  let cold = lm.lxQuerier.grams(for: keyArray)
  let coldEnd = DispatchTime.now().uptimeNanoseconds
  let warmStart = DispatchTime.now().uptimeNanoseconds
  let warm = lm.lxQuerier.grams(for: keyArray)
  let warmEnd = DispatchTime.now().uptimeNanoseconds
  print(String(
    format: "[query] reading=%@ n=%d cold=%.2fms warm=%.2fms",
    reading, cold.count,
    Double(coldEnd - coldStart) / 1e6, Double(warmEnd - warmStart) / 1e6
  ))
  _ = warm
  exit(0)
}

if options.loadOnly {
  // `mmap` 一欄記錄本次載入之方式：兩者之載入耗時與記憶體特性不同，不記則無從分辨。
  print(String(
    format: "[load] textmap=\"%@\" validate=%@ mmap=%@ elapsed=%.1fms",
    options.textMapPath,
    options.validateValues ? "strict" : "trusted",
    PrefMgr.sharedSansDidSetOps.coreLexiconMMAPEnabled ? "on" : "off",
    loadElapsedMs
  ))
  exit(0)
}

if var corpusPath = options.evalCorpusPath {
  if corpusPath == "sample" || corpusPath == "challenge" {
    guard let sampleURL = Bundle.module.url(
      forResource: "rerank-eval-\(corpusPath)",
      withExtension: "json",
      subdirectory: "Resources"
    ) else {
      FileHandle.standardError.write(Data("找不到內附語料：\(corpusPath)\n".utf8))
      exit(2)
    }
    corpusPath = sampleURL.path
  }
  guard let data = FileManager.default.contents(atPath: corpusPath) else {
    FileHandle.standardError.write(Data("找不到語料檔：\(corpusPath)\n".utf8))
    exit(2)
  }
  let corpus: RerankEvalCorpus
  do {
    corpus = try JSONDecoder().decode(RerankEvalCorpus.self, from: data)
  } catch {
    FileHandle.standardError.write(Data("語料解析失敗：\(error)\n".utf8))
    exit(2)
  }
  guard let results = BenchRunner.runRerankEval(
    corpus: corpus,
    limit: options.evalLimit,
    tau: options.evalTau,
    source: options.evalSource,
    dumpCandidates: options.evalDumpCandidates
  ) else {
    FileHandle.standardError.write(Data("會話未就緒。\n".utf8))
    exit(3)
  }
  let report = RerankEvalReport(
    corpus: corpusPath,
    limit: options.evalLimit,
    tau: options.evalTau,
    summary: Homa.RerankEvalSummary(results: results),
    results: results
  )
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  guard let reportData = try? encoder.encode(report) else {
    FileHandle.standardError.write(Data("報告編碼失敗。\n".utf8))
    exit(3)
  }
  if let outPath = options.evalOutPath {
    do {
      try reportData.write(to: URL(fileURLWithPath: outPath))
    } catch {
      FileHandle.standardError.write(Data("報告寫入失敗：\(error)\n".utf8))
      exit(2)
    }
  }
  if options.json {
    print(String(decoding: reportData, as: UTF8.self))
  } else {
    print(
      String(
        format: "[eval] corpus=\"%@\" cases=%d limit=%d",
        corpusPath,
        results.count,
        options.evalLimit
      )
    )
    for result in results {
      let rank = result.expectedRank.map(String.init) ?? "-"
      let gap = result.scoreGapToSecond.map { String(format: "%.4f", $0) } ?? "-"
      print(
        String(
          format: "  %@ n=%d distinct=%d expectedRank=%@ gap=%@ ms=%.3f baseline=\"%@\"",
          result.caseID,
          result.candidateCount,
          result.distinctCandidateCount,
          rank,
          gap,
          result.nBestMilliseconds,
          result.baselineText
        )
      )
    }
    let recall = report.summary.recallAtK
      .sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
      .map { "@\($0.key)=\(String(format: "%.2f", $0.value))" }
      .joined(separator: " ")
    let ranking = report.summary.rankingAtK
      .sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
      .map { "@\($0.key)=\(String(format: "%.2f", $0.value))" }
      .joined(separator: " ")
    print(
      String(
        format: "[eval] coverage=%.2f covered=%d/%d recall=%@ ranking=%@ eligible=%.2f nHist=%@ meanDistinct=%.2f p50=%.3fms p95=%.3fms",
        report.summary.coverageRate,
        report.summary.expectedPresentCount,
        report.summary.expectedCaseCount,
        recall,
        ranking,
        report.summary.eligibleRate,
        report.summary.candidateCountHistogram
          .sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }
          .map { "\($0.key):\($0.value)" }
          .joined(separator: ","),
        report.summary.meanDistinctCandidateCount,
        report.summary.p50Milliseconds,
        report.summary.p95Milliseconds
      )
    )
  }
  exit(0)
}

guard let result = BenchRunner.run(
  keys: options.keys,
  count: options.count,
  warmup: options.warmup,
  resetEachRound: options.resetEachRound
) else {
  FileHandle.standardError.write(Data("按鍵序列無可用字元。\n".utf8))
  exit(2)
}

let stats = result.stats
let keysDisplay = escape(options.keys)
let preview = escape(String(result.committed.prefix(12)))
if options.json {
  let perChar = result.perChar
    .sorted { $0.value > $1.value }
    .map { "\"\(escape(String($0.key)))\":\(String(format: "%.1f", $0.value))" }
    .joined(separator: ",")
  print(
    """
    {"textmap":"\(options.textMapPath)","keys":"\(keysDisplay)","count":\(options.count),\
    "n":\(stats.count),"p50":\(String(format: "%.1f", stats.p50)),\
    "p90":\(String(format: "%.1f", stats.p90)),"p99":\(String(format: "%.1f", stats.p99)),\
    "max":\(String(format: "%.1f", stats.max)),\
    "committed":\(
      result.committed
        .count
    ),"sentence":"\(escape(result.committed))","preview":"\(preview)",    "rounds":[\(result.rounds.map { String(
      format: "%.1f",
      $0
    )
    }.joined(separator: ","))],"perChar":{\(perChar)}}
    """
  )
} else {
  let perChar = result.perChar
    .sorted { $0.value > $1.value }
    .prefix(6)
    .map { String(format: "%@:%.0f", escape(String($0.key)), $0.value) }
    .joined(separator: " ")
  print(
    "[bench] textmap=\"\(options.textMapPath)\" keys=\"\(keysDisplay)\" count=\(options.count)"
      + " n=\(stats.count)"
      + String(
        format: " p50=%.1fµs p90=%.1fµs p99=%.1fµs max=%.1fµs",
        stats.p50, stats.p90, stats.p99, stats.max
      )
      + " committed=\(result.committed.count) preview=\"\(preview)\""
      + " perChar=[\(perChar)]"
  )
}
