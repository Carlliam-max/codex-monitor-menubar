# Codex Monitor macOS 選單列版

[English](README.md) · 繁體中文 · [更新記錄](CHANGELOG.md)

在 Mac 選單列查看本機 Codex 對話的 token 用量。點開圖表圖示、選擇對話，就能看到上下文用量、會話累計輸入與輸出，以及最近一次請求和整個會話的快取命中率。

工具直接讀取本機的 Codex 會話索引與 JSONL 記錄，資料留在 Mac 上。一般 ChatGPT 對話與雲端 Work 的用量不在支援範圍內。

若要讀取壓縮的 `.jsonl.zst` 紀錄，`/Applications/ChatGPT.app` 內附的 Node 執行環境須支援 Zstandard。即使已在面板內切換對話，也可點擊面板外部將它收起。

## 建置與開啟

需要 macOS 14 或更新版本、Xcode Command Line Tools、Python 3.9 或更新版本，以及至少一個已寫入用量的本機 Codex 對話。曾在 macOS 上搭配 ChatGPT 桌面版 build 30866 測試。

```bash
/bin/bash build.sh
open "dist/Codex Monitor.app"
```

點選 Mac 選單列的圖表圖示，從下拉選單選擇對話。點「退出 Monitor」即可停止工具。

- **語言**可選**跟隨系統、繁體中文**或 **English**。新使用者預設跟隨系統，依照 macOS 語言偏好順序選擇第一個支援的語言。找不到相符語言時使用 English。原本手動選擇的語言會保留。對話標題沿用本機紀錄中的名稱。
- **Token 單位**可選**完整數值、自動縮寫、K、M 或 B**。自動模式會按各個數值的大小選擇單位，例如把 `1,250,000` 顯示成 `1.25M`。百分比仍以百分比顯示。語言和單位偏好會保留到下次啟動。
- **對話選擇**預設為**最近更新的對話**，括號內會顯示目前跟隨的對話。本機有專案資料時，會帶上側欄專案名稱，例如 `Study - 「Review」`，並保留原始標題的符號。選單預設顯示最近更新的 10 個對話，可按**顯示全部**展開 Monitor 可讀取的完整清單。若已選取較早的對話，收合時仍會保留該選項。若選了特定對話，面板會固定顯示該對話，數值仍會更新。

## 隨 ChatGPT 啟動

可選用啟動監聽程式，偵測 `/Applications/ChatGPT.app` 開啟後啟動 Monitor。建置完成後，可在專案根目錄試跑：

```bash
app="$(pwd)/dist/Codex Monitor.app"
"$app/Contents/MacOS/CodexMonitor" --watch-chatgpt "$app"
```

手動退出 Monitor 後，監聽程式會等到下一次開啟 ChatGPT 再啟動它。若要常駐，可把上面的命令與參數登記為使用者的 LaunchAgent。ChatGPT 可以照常從原本的圖示開啟，監聽程式無需重開它。

## 作者與授權

本專案沿用 Kevin Ke 的 [Codex Monitor](https://github.com/KevinKE93/Codex-Monitor) 日誌解析器，`context_token_inspector.py` 與[上游提交 `56b2ea3`](https://github.com/KevinKE93/Codex-Monitor/blob/56b2ea3602cf8395bdc9d0513a8088f8e38d657e/scripts/context_token_inspector.py) 相同。這個版本新增 Swift 選單列介面、快取命中率顯示，以及可選的 ChatGPT 啟動監聽。原作者的著作權聲明及 MIT 授權條款見 [LICENSE](LICENSE)。
