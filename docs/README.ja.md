# MacBatteryGuard (日本語)

[English](../README.md) · [한국어](README.ko.md) · **日本語** · [简体中文](README.zh-CN.md)

**root 権限や `pmset disablesleep` を使わずに MacBook の蓋を閉じたままコーディングエージェントを動かし続け、同時に 100% 張り付きや発熱によるバッテリー劣化を防ぐメニューバーアプリです。**

**Apple Silicon MacBook（`arm64`、M1–M4+、macOS 14+ / Sequoia / Tahoe / 27+）** 向けの無料オープンソース（MIT）ネイティブ SwiftUI アプリ＋JSON CLI。テレメトリや自動バックグラウンド通信はなく、English・한국어・日本語・简体中文を再起動なしで即座に切り替えられます。

<p align="center">
  <img src="../Assets/screenshots/ja-awake.png" alt="MacBatteryGuard スリープ防止タブ (日本語)" width="340" />
  <img src="../Assets/screenshots/ja-battery.png" alt="MacBatteryGuard バッテリータブ (日本語)" width="340" />
</p>

---

## インストール

### エージェント経由で導入（アプリ＋同梱 Skill）

Codex・Claude Code・OpenCode・Antigravity・Kiro に貼り付けてください：

```text
Install MacBatteryGuard and its bundled agent skill on my Mac. Follow https://raw.githubusercontent.com/bunnyloop7/MacBatteryGuard/main/docs/install-agent.md
```

### Homebrew でインストール（推奨）

```zsh
brew install --cask bunnyloop7/tap/macbatteryguard
```

### 手動（`.dmg`）またはソースビルド

1. [GitHub Releases](https://github.com/bunnyloop7/MacBatteryGuard/releases/latest) から `MacBatteryGuard-*-arm64.dmg` を取得し、`/Applications/` へドラッグします。
2. 現在は ad-hoc 署名ビルドのため、初回起動時に Gatekeeper でブロックされた場合は **システム設定 → プライバシーとセキュリティ → このまま開く**、またはターミナルで1回実行してください：
   ```zsh
   xattr -dr com.apple.quarantine /Applications/MacBatteryGuard.app
   ```
3. **同梱エージェント Skill の導入（任意）：**
   ```zsh
   npx skills add /Applications/MacBatteryGuard.app/Contents/Resources/Skills/macbatteryguard --skill macbatteryguard -g -a '*'
   ```
4. **ソースビルド（Command Line Tools のみ・フル Xcode 不要）：**
   ```zsh
   swift run macbatteryguardd probe
   swift run macbatteryguardd selftest
   bash scripts/build-app.sh
   cp -R dist/MacBatteryGuard.app /Applications/
   ```

---

## 蓋閉じスリープ防止 & コーディングエージェント（root 不要）

- **管理者権限不要の蓋閉じ維持:** `caffeinate -ims` と IOKit クラムシェル制御（`kPMSetClamshellSleepState`）＋監視子プロセスを使用。`pmset disablesleep 1` に頼らず、停止・終了時に標準スリープへ自動復帰します。
- **プロンプト実行の自動検知:** **Codex・Claude Code・Antigravity・OpenCode・Kiro** が実際に稼働中の間だけスリープを防止。監視アプリ・CPU 使用率（`30/50/70%`）・音声出力/通話・外部ディスプレイによる自動防止にも対応します。
- **安全自動停止:** 過熱やバッテリー残量低下（既定 `20%`）で自動解除。稼働中の MacBook を閉じたバッグに入れないでください。
- **実験的機能 — 蓋閉じ画面維持＋0% 減光（既定オフ・実機未検証）:** GUI/ブラウザエージェント向けの任意オプション。減光前に元の明るさとディスプレイ UUID を保存し、開蓋・停止・アプリ再起動時に自動復元します（手動で明るくした場合は上書きしません。クラッシュ後にアプリを再起動しない場合は輝度アップキーで手動回復できます）。

### `awake` JSON CLI

起動中のメニューバーアプリのユーザー専用ソケット（`~/Library/Caches/com.bunnyloop7.mbg/app.sock`）と通信するため Helper や root は不要です。

```zsh
CLI="/Applications/MacBatteryGuard.app/Contents/MacOS/macbatteryguardd"

$CLI awake status --json
$CLI awake ensure 2h --json
$CLI awake preflight --json
$CLI awake stop --session <id> --json
$CLI awake schema
```

---

## バッテリー長寿命保護

| プリセット | 常時接続 (60%) *(Helper 必要)* | 携帯兼用 (80%) *(標準推奨)* |
| :--- | :--- | :--- |
| 充電上限 / Sailing | `60%`（`50–60%` Sailing） | `80%`（`70–80%` Sailing） |
| 温度保護 | 発熱 `36°C` 停止 / `33°C` 再開（＋任意低温保護 `<5°C`） | 同左 |
| Top Up（`100%`） | ワンクリック、4時間後または抜線時に自動復帰 | 同左 |
| スリープ中充電 | スリープ中は充電停止 | macOS 27+/FW の安全上限維持 |

### 対応環境マトリクス

| 機能 | macOS 27+（Helper なし） | macOS 27+ + Helper | macOS 26 以下 + Helper |
| :--- | :--- | :--- | :--- |
| 蓋閉じ維持・エージェント自動検知・`awake` CLI | 対応 | 対応 | 対応 |
| 充電上限 | `80%–100%` | `50%–100%` | `50%–100%`（SMC 直接） |
| Top Up（自動復帰） | 対応 | 対応 | 対応 |
| Sailing・温度保護・一時停止・放電・キャリブ・電源モード | 非対応 | 対応 | 対応 |

---

## プライバシー・ロードマップ・アンインストール

- **既定オフライン:** 自動通信・テレメトリなし。設定タブの **アップデートを確認** はクリック時のみ GitHub Releases を1回参照します。
- **今後の計画:** 有料 Apple Developer ID 署名・公証、コード署名検証 IPC、macOS 27+ コントロールセンターウィジェット（Team ID と App Groups 権限が必要）は将来の署名版リリースで対応予定です。
- **アンインストール:** Helper 導入済みの場合は **設定 → 拡張制御 (Helper) → 削除** を先に実行し、`brew uninstall --cask macbatteryguard`（またはアプリをゴミ箱へ移動）を行います。任意で `rm -rf ~/Library/Application\ Support/MacBatteryGuard ~/Library/Caches/com.bunnyloop7.mbg` を削除してください。
