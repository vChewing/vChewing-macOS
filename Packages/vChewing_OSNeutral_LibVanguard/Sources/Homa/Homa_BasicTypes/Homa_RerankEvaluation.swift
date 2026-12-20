// (c) 2025 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

extension Homa {
  /// 一次 N-best 量測之結果。純資料，不引用 Foundation，供任何宿主自行序列化。
  ///
  /// - `expectedRank` 是期望句在 N-best 中的名次（1-based）；`nil` 表示未提供期望句，
  ///   或期望句不在 N-best 內。後者以 `expectedText != nil && expectedRank == nil` 分辨。
  /// - `top1Gain` 只在有 `chosenIndex` 時才有值；`nil` 代表本次沒有模型介入。
  public struct RerankEvalResult: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(
      caseID: String,
      expectedText: String? = nil,
      candidates: [CandidatePath],
      chosenIndex: Int? = nil,
      tau: Double? = nil,
      eligible: Bool = true,
      nBestMilliseconds: Double = 0
    ) {
      let texts = candidates.map(\.text)
      let baseline = candidates.first
      let validChosenIndex = chosenIndex.flatMap { candidates.indices.contains($0) ? $0 : nil }
      let expectedRank = expectedText.flatMap { expected in
        texts.firstIndex(of: expected).map { $0 + 1 }
      }
      let gap: Double? = if candidates.count > 1 {
        candidates[0].score - candidates[1].score
      } else {
        nil
      }

      self.caseID = caseID
      self.eligible = eligible
      self.expectedText = expectedText
      self.baselineText = baseline?.text ?? ""
      self.baselineScore = baseline?.score ?? 0
      self.candidateCount = candidates.count
      self.distinctCandidateCount = Set(texts).count
      self.expectedRank = expectedRank
      self.chosenIndex = validChosenIndex
      self.chosenRank = validChosenIndex.map { $0 + 1 }
      self.chosenText = validChosenIndex.map { texts[$0] }
      self.top1Gain = validChosenIndex.map { candidates[$0].score - (baseline?.score ?? 0) }
      self.scoreGapToSecond = gap
      self.wouldSkip = if let gap, let tau { gap >= tau } else { false }
      self.nBestMilliseconds = nBestMilliseconds
    }

    // MARK: Public

    public let caseID: String
    /// baseline 是否符合目前 rerank eligibility（A4：可含多字詞／n-gram，
    /// 但座標、來源、explicit 與分數完整性皆須通過）；`false` 代表整次跳過。
    public let eligible: Bool
    public let expectedText: String?
    public let baselineText: String
    public let baselineScore: Double
    public let candidateCount: Int
    public let distinctCandidateCount: Int
    public let expectedRank: Int?
    public let chosenIndex: Int?
    public let chosenRank: Int?
    public let chosenText: String?
    public let top1Gain: Double?
    public let scoreGapToSecond: Double?
    public let wouldSkip: Bool
    public let nBestMilliseconds: Double

    /// 期望句是否出現在 N-best 內。
    public var expectedIsCovered: Bool {
      expectedRank != nil
    }
  }

  /// 多筆 `RerankEvalResult` 之彙總。`recallAtK`／`rankingAtK` 以 `"1"`、`"4"`、`"8"`
  /// 等字串為鍵，避免 JSON 對整數鍵之編碼歧異。`recallAtK` 分母是全部有提供期望句之案例；
  /// `rankingAtK` 分母只計 `expectedIsCovered` 之案例，兩者不可混用。
  public struct RerankEvalSummary: Codable, Hashable, Sendable {
    // MARK: Lifecycle

    public init(results: [RerankEvalResult], ks: [Int] = [1, 4, 8]) {
      let expectedCases = results.filter { $0.expectedText != nil }
      let latencies = results.map(\.nBestMilliseconds).sorted()
      let gains = results.compactMap(\.top1Gain)

      var recall: [String: Double] = [:]
      var ranking: [String: Double] = [:]
      let coveredCases = expectedCases.filter(\.expectedIsCovered)
      for k in ks.sorted() {
        let hits = expectedCases.filter { result in
          guard let rank = result.expectedRank else { return false }
          return rank <= k
        }.count
        recall[String(k)] = expectedCases.isEmpty
          ? 0
          : Double(hits) / Double(expectedCases.count)
        let coveredHits = coveredCases.filter { result in
          guard let rank = result.expectedRank else { return false }
          return rank <= k
        }.count
        ranking[String(k)] = coveredCases.isEmpty
          ? 0
          : Double(coveredHits) / Double(coveredCases.count)
      }

      let coveredCount = coveredCases.count
      self.caseCount = results.count
      self.expectedCaseCount = expectedCases.count
      self.expectedPresentCount = coveredCount
      self.coverageRate = expectedCases.isEmpty
        ? 0
        : Double(coveredCount) / Double(expectedCases.count)
      self.recallAtK = recall
      self.rankingAtK = ranking
      self.meanCandidateCount = results.isEmpty
        ? 0
        : Double(results.reduce(0) { $0 + $1.candidateCount }) / Double(results.count)
      self.meanDistinctCandidateCount = results.isEmpty
        ? 0
        : Double(results.reduce(0) { $0 + $1.distinctCandidateCount }) / Double(results.count)
      self.meanTop1Gain = gains.isEmpty ? nil : gains.reduce(0, +) / Double(gains.count)
      self.eligibleRate = results.isEmpty
        ? 0
        : Double(results.filter(\.eligible).count) / Double(results.count)
      var histogram: [String: Int] = [:]
      for result in results {
        histogram[String(result.candidateCount), default: 0] += 1
      }
      self.candidateCountHistogram = histogram
      self.skipCount = results.filter(\.wouldSkip).count
      self.p50Milliseconds = Self.percentile(latencies, 0.5)
      self.p95Milliseconds = Self.percentile(latencies, 0.95)
    }

    // MARK: Public

    public let caseCount: Int
    public let expectedCaseCount: Int
    public let expectedPresentCount: Int
    /// 期望句出現在 N-best 內的比例；分母是「有提供期望句」之案例數。
    /// 這是覆蓋層：只看正解有沒有進榜，不看名次。
    public let coverageRate: Double
    /// 期望句在前 k 條內之比例；分母是全部有提供期望句之案例（包含未覆蓋者）。
    public let recallAtK: [String: Double]
    /// 條件於已覆蓋案例之排名比例；分母是 `expectedIsCovered` 為真之案例數。
    public let rankingAtK: [String: Double]
    public let meanCandidateCount: Double
    public let meanDistinctCandidateCount: Double
    public let meanTop1Gain: Double?
    /// baseline 全 eligible 的案例比例；分母是所有案例。
    public let eligibleRate: Double
    /// N-best 條數分布，鍵為條數字串（`"1"`、`"2"`…）。
    public let candidateCountHistogram: [String: Int]
    public let skipCount: Int
    public let p50Milliseconds: Double
    public let p95Milliseconds: Double

    // MARK: Private

    /// 最近秩次百分位；空陣列回 0。
    private static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
      guard !sorted.isEmpty else { return 0 }
      let rank = Int((fraction * Double(sorted.count)).rounded(.up)) - 1
      return sorted[Swift.min(Swift.max(rank, 0), sorted.count - 1)]
    }
  }
}
