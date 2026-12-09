# Changelog / 更新記錄

Times use Hong Kong time (UTC+08:00). / 時間以香港時間（UTC+08:00）記錄。

## 2026-12-09 15:59:03

- Read compressed `.jsonl.zst` usage records alongside plain JSONL records.
- Start with 10 recent conversations and use **Show all** to expand the list. Add spaces around the dash between the project name and conversation title.
- Prefer the desktop SQLite settings for project membership and use the legacy JSON settings for compatibility.
- Dismiss the panel on an outside click after using the conversation, language, or token unit menus.
- 支援讀取一般 JSONL 與壓縮的 `.jsonl.zst` 用量紀錄。
- 預設顯示最近更新的 10 個對話，可按**顯示全部**展開。專案名稱和對話標題之間的連字號兩側各加一個空格。
- 優先從桌面端的 SQLite 設定讀取專案歸屬，並相容舊版 JSON 設定。
- 使用對話、語言或 Token 單位選單後，點擊面板外部即可收起面板。

## 2026-12-08 23:07:55

- The latest-conversation option now shows which conversation it follows. Conversation labels use the sidebar project name when available and preserve the original title punctuation.
- 「最近更新的對話」會標出目前跟隨的對話。有側欄專案名稱時會一併顯示，並保留原始對話標題中的符號。

## 2026-12-08 12:01:47

- Added **Follow system** as the default language preference for new users. It follows the macOS language preference list and falls back to English. Existing manual choices stay selected.
- 新增**跟隨系統**，作為新使用者的預設語言選項。依照 macOS 語言偏好選擇顯示語言，找不到相符語言時使用 English。原先手動選擇的語言會保留。

## 2026-12-04 10:42:28

- Added Traditional Chinese and English interface choices, plus full, automatic, K, M, and B token formats. The app saves both preferences.
- 新增繁體中文與英文介面切換，以及完整數值、自動縮寫、K、M、B 等 Token 顯示單位。程式會記住兩項偏好。

## 2026-12-04 10:31:01

- Published the initial macOS menu bar version with local context and token metrics, cache hit rates, and an optional ChatGPT launch watcher.
- 首次發布 macOS 選單列版，支援查看本機上下文、Token 用量和快取命中率，並可選擇隨 ChatGPT 啟動。
