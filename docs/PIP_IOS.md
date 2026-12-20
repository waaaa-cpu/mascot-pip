# PiP 版（iPhone）設計 — 浮かせるのは「映像」として

プラットフォーム決定（2026-11-29）: 片岡さんの端末は **iPhone 17**。
Android 版の「他アプリの上に 3D を重ねるオーバーレイ」は iOS では許可されないため、
**Picture-in-Picture（PiP）でキャラを映像として浮かせる**方針に切り替える。
会話 API・返事 JSON・段階計画は Android 版と共通（`docs/API.md`、`docs/api.schema.json`）。

## 先に正直な制約

PiP は「アプリの上に透明なキャラを置く」機能ではない。割り切りが前提になる。

- **PiP は動画の矩形**。透過はできない。背景（単色・グラデーション・景色）は
  映像に焼き込む。角丸と影はシステム側で付く。
- **PiP 内のタッチ操作はほぼ無い**。ユーザーが触れるのはシステム標準の
  再生/一時停止、±シーク、閉じる、アプリに戻る（復帰）だけ。
  ダブルタップや独自ボタンは受け取れない（詳細は「3. インタラクション」）。
- **動画を再生しているアプリが PiP の主体**。PiP 中も映像と音声は
  自アプリが供給し続ける必要がある。
- **PiP 再生中であることが、バックグラウンドで生き続ける理由になる**。
  PiP を閉じるとアプリは通常のサスペンド対象に戻り、後述の会話 API
  サーバーも止まる。「常駐」は PiP が開いている間だけ成立する。
- **iOS アプリのビルドと署名には Mac + Xcode が必須**。この Linux VM では
  Swift アプリのビルド・実機インストールはできない（「5. 工程の分担」）。

## 1. アーキテクチャ

```
ユーザー ──入力（アプリ内 or Muse チャット）──▶ iPhone アプリ (Swift)
                                ┌──────────────────────────────┐
                                │ アプリ内 3D ビュー (WKWebView)  │ ← 全画面表示・設定・入力欄
                                │   three.js + MMD (PMX)        │
                                │ PiP レンダリング経路            │ ← 他アプリ上に浮く小窓
                                │   AVPlayer / AVPiPController  │
                                │ 会話 API (HTTP サーバー)        │ ← Android 版 ApiServer の Swift 版
                                │ 音声: AVSpeechSynthesizer 等   │
                                └──────┬───────────────────────┘
                                       │ Tailscale (WireGuard)
                        ②発言を取得     │     ③返事 (JSON)
                                       ▼
                                AI 本体 (Muse, この VM)
                                  ※ Android 版とまったく同じ役割
```

### (a) アプリ内 3D ビュー

- アプリを開いているときの本画面。Android スケルトンの Web 資産
  （`android/app/src/main/assets/web/` の three.js + MMDLoader）を
  そのまま WKWebView で使う。表情・モーションの JS API
  （`setExpression` / `playMotion` / `speakSegment`）もそのまま流用する。
- 入力欄・detail パネル・設定もここに置く。PiP 中は見えないので、
  detail の長文は「復帰したときに本画面で読む」か、Muse チャット側に残す。

### (b) PiP レンダリング経路

- `AVPictureInPictureController` + `AVPlayerLayer` で動画を再生し、
  ユーザーがホーム画面へ出る / PiP ボタンを押すと小窓化する。
- 前提: `AVAudioSession` を `.playback` カテゴリで有効化し、
  バックグラウンド音声/映像再生の capability を付ける。
- 生き続けるための心臓部は「アイドルモーションのループ再生」。
  何も喋っていない間も PiP で映像が流れ続けることが、(c) のサーバーを
  生かし続ける条件になる。ユーザーが PiP を閉じたら会話ループも終了、
  と割り切る（次にアプリを開いたときに再開）。
- 描画方式は 2 案あり、v1 は案 A を推奨（「2. 描画方式」）。

### (c) 会話 API: 役割は Android 版と同じ

- 既存設計は「スマホ側が HTTP サーバー、Muse がクライアントとして
  接続を取りに来る」（Muse の VM は着信を受けないため）。これは iOS でも
  そのまま採用する。iPhone 側に軽量 HTTP サーバーを持ち、
  `GET /health`、`GET /inbox`（ロングポール）、`POST /reply`、Bearer 認証を
  Android 版 `ApiServer` と同一仕様で実装する（Swift 実装は新規。
  候補: 自前 `NWListener` 実装 / 小規模な組み込み HTTP ライブラリ）。
- 到達経路: iPhone は **Tailscale iOS アプリ**で tailnet に参加する。
  Muse の VM からは従来どおりランタイムプロキシ（ポート 3130）経由で
  iPhone の tailnet アドレス:8765 に接続する。`bridge/bridge.py` は
  接続先ホストを iPhone に向けるだけで無変更で使える。
- iOS 固有の注意:
  - サーバーが応答できるのはアプリが動作中（前面 or PiP 再生中）だけ。
    `/inbox` のロングポール（最大 30 秒）は PiP 再生中は維持できるが、
    省電力のためポーリング間隔と合わせてバッテリー消費を実測すること。
  - Tailscale の VPN トンネルと自アプリの待ち受けは共存できるが、
    ローカルネットワーク許可ダイアログや VPN 再接続で切れる場合がある。
    Muse 側は `/health` 失敗を「PiP が閉じられた」と解釈して待機する。

### (d) 音声経路

- **段階1: `AVSpeechSynthesizer`**（iOS 標準 TTS、日本語音声）。
  segments を順に読み上げ、発話の進行に合わせて PiP のクリップを切り替える。
  音声は PiP 映像とは別系統で出してよい（PiP 側の映像は無音でもよいが、
  その場合も映像再生自体は止めないこと）。
- **段階2/3: Irodori-TTS の Core ML 版**に差し替え。
  Small-MF の Core ML パック（iOS 18 以降向け、約 1.8GB）が公開されているので、
  Android 版の「QNN HTP に詰める」に相当する作業は
  「Core ML で Neural Engine / GPU に載せ、文単位で生成して `AVAudioPlayer` で
  つなぐ」に置き換わる。律速の考え方（文を短く、detail は喋らせない）は共通。
  TTS 実装を差し替え可能にする境界は Android 版の `TtsEngine` と同じ発想で
  Swift 側にも置く。
  - 検証済み（2026-11-30）: `AILogDev/Irodori-TTS-v4.1-Small-MF-CoreML`
    （https://huggingface.co/AILogDev/Irodori-TTS-v4.1-Small-MF-CoreML）。
    8bit版は 1.80GB、iOS 18 / macOS 15 以降。iPhone 17 Pro での計測では
    RTF 約 0.13、前半 PCM まで約 480ms（同リポジトリ `int8/QUALITY.en.md`）。
    上流は `Aratako/Irodori-TTS-v4.1-Small-MF`（MIT）。なお別系統に
    `okayuji/irodori-v4.1-small-mf-coreai-fp32`（Core AI、3.84GB、iOS 27・
    Xcode 27 が必要と記載）もあるが、v1 の差し替え先としては 1.8GB の
    Core ML 8bit 版が現実的。実機での速度・発熱は未計測。
  - 更新（2026-12-18確認）: v5 系の Core ML 移植も公開済み。
    `AILogDev/Irodori-TTS-v5-Small-PDD-CoreML`
    （https://huggingface.co/AILogDev/Irodori-TTS-v5-Small-PDD-CoreML 、
    2026-12-17公開）は DeNA の PDD 2ステップ蒸留モデル＋w384 デコーダーの
    コミュニティ移植で、約1.46GB、iOS 18 以降、オフライン合成可。
    Swift Package／サンプルアプリは `Corvelis/irodori-tts-coreml` v0.4.0。
    iPhone 17 Pro・省メモリ設定の測定例では合算RTF 0.0149〜0.0256、
    合成時ピークRAM約994MiB（参照音声・話し方未指定）。
    片岡さんの iPhone 17（無印）での実測は未確認。段階2/3の第一候補は
    v4.1 MF ではなくこちらに置き換える。

## 2. 描画方式: 2 案比較

| | 案 A: モーションクリップ事前レンダリング | 案 B: ライブレンダリング |
|---|---|---|
| 方式 | idle / wave / nod / smile 等を短いループ動画 (mp4) に焼き、`segments` の motion / expression に合わせて `AVPlayerItem` を切り替える | SceneKit / RealityKit（または WebView の描画）をオフスクリーンで描き、`CVPixelBuffer` → `CMSampleBuffer` 化して `AVSampleBufferDisplayLayer` を PiP ソースにする |
| 表情・モーションの自由度 | クリップの組み合わせ分だけ。増やすほど制作・容量が増える | 任意のモーフ/VMD をリアルタイム再生可。口パク同期も可能 |
| 実装の重さ | 軽い。PiP は通常の動画再生として扱える | 重い。フレームタイミング、ピクセルバッファ変換、発熱・電池、バックグラウンドでの描画継続の検証が要る |
| 画質・背景 | 制作時に固定。背景も焼き込み（PiP は透過不可なので問題にならない） | 実行時に決まる |

**v1 は案 A を推奨**。理由: (1) PiP の制約（透過なし・操作なし）で
案 B の自由度は小窓表示では活きにくい、(2) クリップ制作はこの VM で
オフラインに進められ、Mac が必要な作業を最小化できる、
(3) 会話ループ（API 疎通と TTS）という本丸の検証を描画に引きずられない。
表情は「モーションクリップに表情も焼き込んだバリエーション」で吸収し、
組み合わせ爆発を避けるため v1 のクリップは絞る
（例: idle、idle_smile、wave、nod、surprised、thinking 程度）。
案 B は v2 以降、クリップで足りなくなってから検討する。

## 3. インタラクション（PiP の制限下で）

- **会話の入力は PiP の外で行う**のが基本:
  1. 本アプリの入力欄 / 音声認識（アプリに復帰して使う）
  2. **この Muse チャットに話しかける** — クマが返事 JSON を
     `POST /reply` で iPhone に届ける経路は入力手段に依存しないので、
     PiP でキャラを浮かせたまま、会話自体は Muse アプリで続けるのが
     v1 ではいちばん自然。
- **再生/一時停止の流用（最小限の信号として）**:
  PiP の一時停止は `AVPlayer` の状態変化としてアプリ側で検知できる。
  「一時停止 = 黙って / 次の返事を止めて」という 1 ビットの合図には使える。
  ただし注意: 通話や他アプリの音声割り込みでも一時停止は起きるし、
  ユーザーは「動画を止めただけ」のつもりかもしれない。**意味を持たせるのは
  「読み上げ中の一時停止 = その segment を打ち切る」程度に留め**、
  再生再開 = 続き/次の segment、と対応づけるのが安全。
  シーク（±）ボタンは意味を持たせず無視する。
- **ダブルタップは使えない**。Android 版の「キャラをダブルタップして
  話しかける」は PiP では再現できない（タップはシステム UI に渡る）。
  代替は上記 2 経路の入力のみ。
- PiP 窓の移動・端への退避はシステムのジェスチャで、アプリには通知されない。

## 4. 流用できるもの / 新規のもの

### そのまま流用

- `docs/API.md` の会話 API 仕様（エンドポイント、Bearer、ロングポール）
- `docs/api.schema.json`（segments / detail の返事 JSON、発言ペイロード）
- `bridge/bridge.py`（接続先を iPhone の tailnet アドレスに変えるだけ）
- Web 資産 `assets/web/`（アプリ内 3D ビュー用、およびクリップ制作の素材）

### 新規

- **Swift アプリ本体**: PiP 制御、HTTP サーバー、AVSpeechSynthesizer、
  クリップ再生キュー（segments → クリップ + 読み上げの同期）
- **モーションクリップ一式 (.mp4)**: PMX + VMD を映像化したもの。
  PiP は透過できないため、**背景は単色/グラデーション/景色を焼き込む**
  （色と縦横比は「6. 未決定事項」）
- クリップ制作パイプライン（次節）

## 5. 工程の分担: この VM でできること / Mac が要ること

### この Linux VM でできる（Mac 不要）

1. 会話 API・ブリッジ・スキーマの開発とモックでの疎通確認（済み）
2. **クリップ制作**: PMX + VMD を three.js（既存 Web 資産を流用）で
   ヘッドレス Chromium 描画 → フレーム画像を書き出し → `ffmpeg` で
   H.264 / yuv420p の mp4 にエンコード。ループの継ぎ目処理もここでやる。
   代替経路として Blender + MMD Tools でのレンダリングも可。
3. 定型セリフの事前生成 WAV の作成（段階2以降、Irodori を PC 側で回す分）

### Mac が必須

1. Xcode での Swift アプリのビルドと署名、実機 (iPhone 17) へのインストール
2. PiP の実機挙動の確認（シミュレータでは PiP の検証が不十分）
3. TestFlight 配布や長期インストールのための証明書・プロビジョニング管理
4. （段階2/3）Irodori Core ML モデルの実機での速度・発熱の計測

## 6. 未決定事項・ブロッカー

- **Mac / Xcode の用意**: 片岡さんが Mac を持っているか。無い場合、
  この設計は「クリップと仕様まで作って Mac 環境待ち」で止まる。
- **Apple Developer アカウント**: 無料プロビジョニングはインストール後
  **7 日で失効**し、そのたび Mac から再インストールが必要。
  継続利用するなら有料の Developer Program（年額）が現実解。
- **使う PMX モデルと配布規約**: クリップに焼き込む = モデルの映像化なので、
  元モデルの規約で許可されるか（改変・映像配布・商用可否）を先に確認する。
  モデル自体はこのリポジトリに含めない方針は Android 版と共通。
- **PiP 窓の背景と縦横比**: PiP の表示サイズ・アスペクトは映像のアスペクトに
  引きずられる。全画面景色（16:9）か、キャラ中心の縦寄り（4:5 等）かで
  クリップ制作の前提が変わる。背景色/景色の指定も含めて先に決める。
- Tailscale iOS アプリの常時接続と電池消費の実測（PiP + VPN + ポーリングの併用）。
