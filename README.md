# Codex Monitor for macOS Menu Bar

English · [繁體中文](README.zh-TW.md) · [Changelog](CHANGELOG.md)

A macOS menu bar app for local Codex usage. Select a conversation to see context-window usage, cumulative input and output tokens, and cache hit rates for the latest request and the conversation total.

The app reads the local Codex session index and JSONL files. Reading compressed `.jsonl.zst` records also requires the Node runtime bundled with ChatGPT at `/Applications/ChatGPT.app` to support Zstandard. Data stays on the Mac. Ordinary ChatGPT chats and cloud Work sessions are outside the app's scope.

## Build and run

Requires macOS 14 or later, Xcode Command Line Tools, Python 3.9 or later, and a local Codex session with recorded token usage. Tested on macOS with ChatGPT desktop build 30866.

```bash
/bin/bash build.sh
open "dist/Codex Monitor.app"
```

Click the chart icon in the menu bar and select a conversation. Click outside the panel to dismiss it, including after making a selection. Use **Quit Monitor** in the popover to exit.

- **Language:** Choose **Follow system**, **繁體中文**, or **English**. Follow system is the default for new users. It selects the first supported language in the macOS preference list and falls back to English. Existing manual choices are preserved. Conversation titles come from your local records.
- **Token units:** Choose **Full numbers**, **Automatic**, **K**, **M**, or **B**. Automatic picks a unit for each value, so `1,250,000` appears as `1.25M`. Percentages keep their percentage format. Your language and unit choices are saved for the next launch.
- **Conversation:** **Most recently updated conversation** follows recent local activity and shows the conversation it is tracking in parentheses. When project information is available locally, conversations use their sidebar project label, for example `Study - 「Review」`. Original title punctuation is preserved. The picker starts with the 10 most recent conversations. Use **Show all** to see the full list available to Monitor. An older conversation you have selected stays accessible in the short list. Selecting a named conversation keeps the panel on it while its figures update.

## Start with ChatGPT

The app also includes an optional watcher for the ChatGPT desktop app at `/Applications/ChatGPT.app`. To try it, run the following from the repository directory after building:

```bash
app="$(pwd)/dist/Codex Monitor.app"
"$app/Contents/MacOS/CodexMonitor" --watch-chatgpt "$app"
```

The watcher starts Monitor when ChatGPT opens and waits for the next ChatGPT launch if you quit Monitor manually. For persistent use, register the command and its two arguments as a user LaunchAgent. The watcher leaves the ChatGPT process lifecycle alone and works with the usual ChatGPT icon.

## Credits

This independent project uses Kevin Ke's [Codex Monitor](https://github.com/KevinKE93/Codex-Monitor) log parser, `context_token_inspector.py`, unchanged from [upstream commit `56b2ea3`](https://github.com/KevinKE93/Codex-Monitor/blob/56b2ea3602cf8395bdc9d0513a8088f8e38d657e/scripts/context_token_inspector.py). This version adds the Swift menu bar interface, cache hit rates, and an optional ChatGPT launch watcher. The original copyright and MIT permission notice are in [LICENSE](LICENSE).
