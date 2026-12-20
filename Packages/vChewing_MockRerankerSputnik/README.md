# MockRerankerSputnik

`vchewing-rerank-v1` 的 **stdio mock reranker**，只作為介面示範：不連網、不含模型、不使用任何外部語料。
它與 LibVanguard 的 `ProcessRerankBackend` 以 MCP JSON-RPC 2.0（stdio、每行一則訊息）對話，可供驗證
manifest、Process 生命週期與 rerank 套用流程。

## 建置

```sh
swift build -c release --package-path Packages/vChewing_MockRerankerSputnik
```

Swift 5.10 對位建置（legacy 編譯檢查）：

```sh
make -C Packages/vChewing_MockRerankerSputnik build510
```

## 產生 manifest 與 mock 模型

```sh
BIN=Packages/vChewing_MockRerankerSputnik/.build/release/MockRerankerSputnik
"$BIN" --write-manifest /tmp/vchewing-mock \
  --preferred-text 乙
```

`--write-manifest` 會：

1. 建立目錄；
2. 寫出 `mock-model.json`；
3. 複製目前的執行檔為 `<dir>/MockRerankerSputnik`（可用 `--entrypoint` 改名）；
4. 寫出 `manifest.json`（`vchewing-rerank-v1`，所有欄位皆為靜態預設值）。

本機 ad-hoc 簽章的執行檔可通過 `SecStaticCodeCheckValidity`；
若環境要求特定 Team ID，請於宿主改用 `executableValidator` 檢查。

## 執行

```sh
cd /tmp/vchewing-mock && ./MockRerankerSputnik
```

未帶參數時，程式讀取目前工作目錄的 `mock-model.json`，逐行讀 stdin 並逐行輸出 MCP JSON-RPC 2.0：

1. 宿主送 `initialize`（例如 `protocolVersion: "2025-06-18"`）；回應帶 `capabilities.tools`。
2. 宿主送 notification `notifications/initialized`（無回應）。
3. 宿主送 `tools/list`；工具清單只有 `rerank`。
4. 宿主以 `tools/call`、`name: "rerank"` 呼叫，`arguments` 為：

```json
{
  "generation": 7,
  "context": "測試前文",
  "readingChain": ["a", "b"],
  "candidates": [{"text": "甲", "score": -1}, {"text": "乙", "score": -2}]
}
```

成功時 `result.structuredContent`（也在 `content[0].text` 以 JSON 字串重複）為
`{"generation":7,"scores":[-1,0]}`，`isError` 為 `false`；工具參數錯誤時 `isError` 為 `true`。
`scores` 與候選陣列等長、原序對位，全部為有限數值；宿主以自己的 `weight`／`margin` 融合
後才決定是否改選。若未命中 `mock-model.json` 的 preference，回傳等值的全零分數，
由宿主維持統計順序。

`mock-model.json` 範例：

```json
{
  "version": 1,
  "preferences": [
    {"text": "乙", "context_contains": "測試"}
  ]
}
```

`context_contains` 可省略；命中時該候選得 `0` 分、其餘得 `-1` 分，未命中時全部得 `0` 分。
