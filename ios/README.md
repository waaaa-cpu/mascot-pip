# MascotPiP（iPhone PiP マスコット v1 土台）

iPhone 17 でキャラを Picture-in-Picture（PiP）の小窓として浮かせ、
Muse 側の返事（segments）に合わせてモーションクリップを切り替えながら
読み上げるアプリの土台。設計は `../docs/PIP_IOS.md`（案A: クリップ事前レンダリング）、
会話APIは `../docs/API.md` と共通。

キャラは新しいアバター（銀髪・獣耳・黒ダウンジャケット）。
クリップは待機（idle）と手を振る（wave）の2本を同梱している。

## ⚠️ 先に正直な制約（重要）

- **このコードはまだ一度もビルドされていない。**
  開発環境が Linux VM で Xcode が無いため、Swift のコンパイル・署名・
  実機インストール・PiP の実機挙動確認は一切できていない。
  「動くはずの土台」であって「動作確認済み」ではない。
  Swift 構文チェックもこの環境では実行できなかった（swift コマンド自体が無い）。
- **ビルドと実機インストールには Mac + Xcode が必須。**
- PiP は透過できない動画の矩形。背景はクリップに焼き込み済み
  （ダークグラデーション＋名前表示）。
- PiP 小窓に出るのは映像だけ。字幕・detail・入力欄はアプリ画面側の表示で、
  PiP には出ない（字幕を PiP に出すには映像への焼き込みか
  AVSampleBufferDisplayLayer での合成が必要で、v1 では未実装）。
- PiP を閉じるとアプリはサスペンド対象に戻り、会話APIサーバーも止まる。
  「常駐」は PiP が開いている間だけ。
- 声は v1 では iOS 標準TTS（AVSpeechSynthesizer）。Irodori-TTS は未統合
  （差し替え用の `SpeechEngine` プロトコルだけ用意してある）。

## 構成

```
ios/
├── MascotPiP.xcodeproj/        Xcodeプロジェクト（手書きの project.pbxproj）
├── MascotPiP/
│   ├── MascotPiPApp.swift      @main エントリ
│   ├── ContentView.swift       画面（映像・字幕・入力欄・detail・設定・ログ）
│   ├── MascotController.swift  状態管理＋会話ループ＋APIルーティング
│   ├── PlayerView.swift        AVPlayerLayer + AVPictureInPictureController
│   ├── ClipPlayer.swift        クリップ再生・切り替え・音声セッション
│   ├── ConversationServer.swift 会話APIのHTTPサーバー（NWListener、依存なし）
│   ├── SpeechEngine.swift      TTS抽象化＋AVSpeechSynthesizer実装
│   ├── Models.swift            APIペイロード＋motion→クリップ対応
│   ├── Info.plist              UIBackgroundModes: audio 等
│   ├── Assets.xcassets/        アプリアイコン
│   └── Clips/
│       ├── idle.mp4            待機モーション（540×960, 24fps, 6秒, H.264）
│       └── wave.mp4            手を振る（同上）
└── README.md                   このファイル
```

会話の流れ（`docs/API.md` と同一。iPhone 側がサーバー、Muse 側がクライアント）:

1. アプリの入力欄から発言 → キューに入る
2. Muse 側ブリッジ（`../bridge/bridge.py`）が `GET /inbox`（ロングポール）で取得
3. ブリッジが `POST /reply` で segments/detail を返す
4. アプリが segments を順に「クリップ切り替え＋字幕＋読み上げ」、
   detail はパネル表示のみ（読み上げない）

motion 名とクリップの対応は `Models.swift` の `ClipCatalog`。
v1 は `wave` のみ実クリップがあり、未知・未制作（nod / thinking 等）は
idle にフォールバックする。

## Mac での開き方・ビルド・実機インストール

前提: Mac に Xcode（15以降推奨。デプロイメントターゲットは iOS 17.0）を入れておく。

1. この `ios/` フォルダを Mac にコピーする
   （AirDrop / iCloud / git など。クリップ mp4 も含めて全部）。
2. `MascotPiP.xcodeproj` を Xcode で開く。
   - `project.pbxproj` は手書きなので、開けない・警告が出る場合は
     後述の「プロジェクトが開けない場合」を見ること。
3. 左のプロジェクト設定 → ターゲット `MascotPiP` → **Signing & Capabilities** で
   **Team** に自分の Apple ID（Personal Team）を選ぶ。
   `DEVELOPMENT_TEAM` は空にしてあるので、ここで選ぶまでは署名できない。
4. Bundle Identifier `jp.mascot.agent.pip` が他の人と被ってエラーになる場合は、
   自分のものに変える（例: `jp.<自分の名前>.mascotpip`）。
5. iPhone 17 をケーブルで繋ぎ、iPhone 側で「このコンピュータを信頼」を許可。
   Xcode 上部の実行先に iPhone を選んで ▶（Run）。
6. 初回は iPhone 側で開発者アプリの信頼が必要な場合がある:
   設定 → 一般 → VPNとデバイス管理 → 自分の Apple ID → 信頼。
7. アプリが起動したら「デモ返事」でクリップ切り替え＋読み上げを確認し、
   「PiPで浮かせる」を押してからホーム画面に戻り、小窓が出るか確認する。
   ローカルネットワーク許可ダイアログが出たら許可する
   （会話APIサーバーの待ち受けに必要）。

### 無料プロビジョニング vs 有料アカウント

| | 無料（Personal Team） | 有料 Apple Developer Program |
|---|---|---|
| 費用 | 無料（Apple ID のみ） | 年額（$99/年 程度） |
| インストール有効期限 | **7日で失効**。そのたび Mac から再インストールが必要 | 1年（プロビジョニングプロファイルの期限まで） |
| インストールできる端末 | 自分の端末のみ、台数制限あり | 登録端末100台まで |
| TestFlight | 使えない | 使える |

まず試すだけなら無料で十分。日常的に浮かせっぱなしにしたいなら、
7日ごとの再インストールが現実的でないので有料が現実解。

### プロジェクトが開けない場合

`project.pbxproj` は Linux 上で手書きしたもので、Xcode で開けるか未検証。
開けない場合は次のどちらかで作り直す（ソースとクリップはそのまま使える）:

- Xcode で新規 iOS App プロジェクト（SwiftUI、iOS 17）を作り、
  `MascotPiP/` の Swift ファイル・Info.plist・Assets.xcassets・Clips/*.mp4 を
  ドラッグして追加する。Info.plist はターゲットの Info 設定で
  `UIBackgroundModes` に `audio` を追加し直すこと。
- XcodeGen（`brew install xcodegen`）が使える環境なら project.yml から生成する
  （project.yml は未同梱。必要になったら作る）。

## Tailscale 接続手順

会話APIは平文HTTP＋Bearerトークンで、Tailscale（WireGuard）の内側で
使う前提（`docs/API.md`）。インターネットに直接晒さないこと。

1. iPhone に Tailscale アプリを入れ、自分の tailnet にログインして接続する。
2. アプリの「接続設定」で Bearer トークンを任意の文字列に変更する
   （既定値 `dev-token` のまま使わない）。
3. Muse 側（この VM）でブリッジを起動する。接続先は iPhone の
   tailnet 名 or 100.x アドレス、トークンはアプリと一致させる:

   ```sh
   export MASCOT_PHONE_HOST=<iPhoneのtailnet名 or 100.xアドレス>
   export MASCOT_TOKEN=<アプリで設定したトークン>
   python3 ../bridge/bridge.py --demo
   ```

   VM から tailnet へはランタイムプロキシ経由が必要な場合がある。
   詳細は `../bridge/bridge.py` 冒頭コメント（`--proxy` / `MASCOT_PROXY`）。
4. アプリで PiP を開始した状態（＝アプリが生きている状態）で、
   入力欄から発言を送ると、ブリッジが取得して返事を返し、
   クリップ切り替え＋読み上げが起きるはず（未検証）。

疎通確認だけなら、同じネットワークの Mac から:

```sh
curl http://<iPhoneのアドレス>:8765/health
# {"status":"ok","version":"0.1.0","queue":0} が返ればサーバーは生きている
```

## 未実装・未検証の一覧（正直版）

未検証（Mac + 実機が無いと確認できないもの）:

- Swift コード全体のコンパイル可否（構文チェックすら未実施）
- `project.pbxproj` が Xcode で開けるか
- PiP の開始・自動PiP化・バックグラウンド継続の実機挙動
- NWListener サーバーが Tailscale 経由で到達できるか
  （ローカルネットワーク許可・VPN 共存の実挙動）
- AVSpeechSynthesizer の読み上げとクリップ切り替えの同期感
- PiP 一時停止の検知（rate 監視）が意図通り segment 打ち切りになるか
- バッテリー消費（PiP + VPN + ロングポールの併用）

未実装（意図的に v1 から外したもの）:

- Irodori-TTS v5 PDD2 Core ML 統合（`SpeechEngine` の差し替え口のみ）
- nod / thinking / surprised / idle_smile クリップ（idle / wave のみ）
- PiP 小窓への字幕表示（映像合成が必要）
- 音声入力（音声認識）。入力はテキスト欄のみ
- TLS + 証明書ピンニング（段階2。現状は Tailscale 内の平文HTTP）
- Dynamic Island / Live Activity / ウィジェット
- アプリ内 3D ビュー（WKWebView + three.js）。v1 はクリップ映像のみ

## 次に必要な決定事項

1. **Mac の有無** — 無いとビルド・実機確認に進めない。これが最大のブロッカー。
2. **Apple Developer アカウント** — 無料（7日失効）で試すか、有料にするか。
3. **声** — iOS標準TTSのままでよいか、Irodori-TTS v5 PDD2 Core ML
   （約1.46GB）統合に進むか。進む場合、参照音声・話し方の指定も必要。
4. 追加クリップ（nod / thinking 等）の制作要否と、PiP 窓の背景デザインの好み。

## Macが無い場合のルート（2026-12-20 追記）

ユーザーはMacを持たず、Windows 11デスクトップ＋WindowsノートPCのみ。この場合:

1. **ビルド**: このリポジトリをGitHubに置き、`.github/workflows/build-ipa.yml`（GitHub ActionsのmacOSランナー）で未署名IPAをビルドしてArtifactsからダウンロードする。公開リポジトリならmacOSランナーは無料枠で使える（プライベートは分数消費が大きい点に注意）。
2. **インストール**: Windows上でSideloadly / AltStore / SideStoreのいずれかを使い、無料Apple IDで署名してiPhoneへ入れる。無料署名は7日で失効するので、週1回の再署名（AltStore/SideStoreはWi-Fi経由で更新可）が必要。同時に入れられるサイドロードアプリは3つまで。
3. 有料Apple Developer（年$99）にすると署名が1年になり、TestFlight配布も可能になる。

なおWindowsデスクトップ（Ryzen 7 5700X / RX 9060 XT 16GB）は、Irodori-TTSの音声生成やクリップレンダリング、会話ブリッジのサーバー役として活用できる。
