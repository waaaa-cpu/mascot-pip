# Mascot Agent（スマホの画面を歩く AI マスコット）

Android のホーム画面に 3D キャラを重ねて表示し、遠隔の AI エージェント
（Muse、この VM 上で動作）と会話する仕組みの、ゼロからの再実装スケルトン。
元デザイン: APK 1つ（Termux 不要）、3D 表示も音声合成もスマホの中で動かし、
考えるのは別のマシンの AI。

> **現在の状態: 段階1のスケルトン。APK はまだビルドできない。**
> この開発環境には JDK / Android SDK / Gradle が無いため、ソースと
> ドキュメント、VM 側ブリッジの動作確認までが成果物。

## アーキテクチャ

```
ユーザー ──ダブルタップ/入力──▶ Android アプリ (APK 1つ)
                                ┌──────────────────────────────┐
                                │ 入力欄・詳細パネル (ネイティブ View) │
                                │ 3Dキャラ (WebView)            │
                                │   three.js + MMD (PMX)        │
                                │   トゥーンシェーダー / 約60fps   │
                                │ Foreground Service (Java)     │
                                │   会話の受け渡し・音声の順番・設定 │
                                │ 会話 API (HTTP サーバー)        │
                                └──────┬───────────────────────┘
                                       │ Tailscale (WireGuard)
                        ②発言を取得     │     ③返事 (JSON)
                                       ▼
                                AI 本体 (Muse, この VM)
                                  発言を読み、返事を書き、
                                  表情・モーションも選ぶ
```

返事 JSON（詳細は `docs/API.md`、スキーマは `docs/api.schema.json`）:

```json
{
  "segments": [
    {"text": "こんばんは、届いてるよ。", "expression": "smile", "motion": "wave"}
  ],
  "detail": "画面パネルに出す詳しい情報。ここは読み上げない。"
}
```

- `segments`: 文ごとに読み上げる短い文 + 表情 + モーション
- `detail`: 長い説明は喋らせず、画面に出して TTS の律速を回避する

## 段階計画

| 段階 | 内容 | 状態 |
|---|---|---|
| 1 | 会話 + 3D 表示。TTS は `TtsEngine` インターフェース越しのスタブ（Android 標準 TextToSpeech にフォールバック可） | このスケルトン |
| 2 | Irodori-TTS を素で入れる（喋るが遅い: 5秒の文に数十秒が目安） | 未着手 |
| 3 | DiT + Codec を NPU (QNN HTP / Hexagon v81) に詰める。目安: 8秒の声を約1.9秒、15秒まで 1.9〜2.5秒 (Snapdragon 8 Elite Gen 5 実機作例) | 未着手 |

段階1の通信は Tailscale 内側前提で平文 HTTP + Bearer トークンでよい。
段階2以降で TLS 1.3/1.2 + 証明書ピンニングを足す（`docs/API.md` 参照）。

## ディレクトリ

- `docs/API.md` — 会話 API 仕様
- `docs/api.schema.json` — 返事 / 発言ペイロードの JSON Schema
- `android/` — Android プロジェクトスケルトン (Java)
  - `MainActivity` — 権限リクエスト + サービス起動
  - `MascotService` — Foreground Service。本体
  - `ApiServer` — 依存なし (ServerSocket) の最小 HTTP サーバー
  - `OverlayController` — オーバーレイ窓 (WebView + 入力パネル)
  - `TtsEngine` / `AndroidTtsEngine` — TTS 抽象化とスタブ実装
  - `app/src/main/assets/web/` — three.js + MMDLoader のキャラ表示
  - `app/src/main/assets/model/` — PMX 置き場 (既定名 `kafka.pmx`、要・利用規約確認済みのモデル)
- `bridge/` — VM 側ブリッジ (Python 3 標準ライブラリのみ)
  - `bridge.py` — スマホの `/inbox` をポーリングし、返事を `/reply` に返す
  - `mock_phone.py` — スマホ役のモック。ブリッジのスモークテスト用

## ビルド前提（段階1を APK にするために必要）

- JDK 17
- Android SDK (compileSdk 35 想定)
- Gradle Wrapper — SDK が入った環境で `gradle wrapper --gradle-version 8.9`
  を実行して生成する（このリポジトリには wrapper jar を含めていない）
- 実機: オーバーレイ表示と WebView が動く Android 端末。
  段階3は Snapdragon 8 Elite Gen 5 (SM8850 / Hexagon v81) 級が必要

## セットアップ手順（予定）

1. 上記前提を入れた環境で `android/` を開き、Gradle Wrapper を生成して
   `./gradlew assembleDebug` で APK をビルドする。
2. モデルファイルを `android/app/src/main/assets/model/kafka.pmx`
   （＋テクスチャ一式）に置く。ファイル名を変える場合は
   `assets/web/main.js` の `MODEL_URL` を変更する。
3. スマホとこの VM を同じ Tailscale ネットワーク (tailnet) に入れる。
   - スマホ: Tailscale アプリでログイン
   - VM 側: Tailscale コネクタの手順で参加を承認する
4. アプリを起動し、オーバーレイ / マイク / 通知の権限を許可する。
   Foreground Service が会話 API をポート 8765 で待ち受ける。
5. VM 側でブリッジを起動する（次節）。Bearer トークンはアプリ側設定と
   `MASCOT_TOKEN` を一致させる。

## ブリッジの使い方とスモークテスト

```sh
# 実機相手
export MASCOT_PHONE_HOST=<スマホの tailnet 名 or 100.x アドレス>
export MASCOT_TOKEN=<アプリと共通のトークン>
python3 bridge/bridge.py            # ポーリング継続
python3 bridge/bridge.py --demo     # 定型の返事 JSON を返す

# モック相手のスモークテスト（実機不要）
python3 bridge/mock_phone.py --port 8765 &
python3 bridge/bridge.py --demo --once --host 127.0.0.1 --port 8765 --token dev-token
```

Tailscale 経由の実トラフィックは、この VM ではランタイムプロキシ
（ポート 3130 に差し替えたもの）を通す必要がある。`--proxy` オプション /
環境変数 `MASCOT_PROXY` で指定する。詳細は `bridge/bridge.py` の冒頭コメント。

## 未解決・端末情報待ち

- 片岡さんの Android 端末の機種 / SoC / Android バージョン（段階3の可否）
- 使う PMX モデルとその配布規約（モデル自体はこのリポジトリに含めない）
- 投稿者の APK が入手できるか、完全自作で進めるか

## プラットフォーム決定（2026-11-29）: iPhone + PiP 方式

片岡さんの端末は **iPhone 17** のため、Android オーバーレイ方式は採らず、
**Picture-in-Picture でキャラを映像として浮かせる iPhone 版**を本命とする。
設計は `docs/PIP_IOS.md` を参照（会話 API・返事 JSON・ブリッジは本書の
Android 版と共通。ビルドには Mac + Xcode が別途必要）。

なお Android スケルトンは手作業ビルド（javac / d8 / aapt2 / apksigner）で
デバッグ APK の生成まで到達しており、成果物は
`android/build-manual/mascot-agent-debug.apk` にある。

## iOS PiP 版の土台（2026-12-20）

ユーザーの承認を受け、`ios/` に Swift/SwiftUI の PiP アプリ土台を作成した
（クリップ切り替え再生、会話APIサーバー、AVSpeechSynthesizer、入力UI）。
ただしこの VM には Xcode が無いため**未ビルド・未検証**。
詳細・Mac での手順・未実装一覧は `ios/README.md` を参照。
