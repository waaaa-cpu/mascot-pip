# PiP 版モーションクリップ制作仕様（v1）

作成日: 2026-11-29。`docs/PIP_IOS.md` の案 A（モーションクリップ事前レンダリング）を
具体化したもの。Mac 不要でこの VM から進められる作業の仕様書。

## v1 クリップ一覧（6本に絞る）

| クリップ | 用途（segments の motion / expression に対応） | 長さ | ループ |
|---|---|---|---|
| idle | 待機。何も喋っていない間の心臓部（PiP を生かし続ける） | 4秒 | シームレス |
| idle_smile | 待機＋笑顔 | 4秒 | シームレス |
| wave | 挨拶（`motion: "wave"`） | 2秒 | 1回再生→idle へ |
| nod | うなずき（`motion: "nod"`） | 2秒 | 1回再生→idle へ |
| surprised | 驚き（`expression: "surprised"`） | 2秒 | 1回再生→idle へ |
| thinking | 考え中 | 3秒 | シームレス |

表情はクリップに焼き込む（モーフの組み合わせ爆発を避ける）。

## 映像仕様（提案・未決定）

- 解像度: 540×960（9:16 縦）。立ち姿のキャラ中心の小窓を想定。
  16:9 横長にするかは未決定。決まればここを書き換える。
- フレームレート: 30fps。コーデック: H.264 / yuv420p（PiP・AVPlayer 互換）。
- 背景: PiP は透過不可のため映像に焼き込む。単色・グラデーション・景色の
  いずれかは未決定。既定案はダークグラデーション。
- 音声: クリップ自体は無音。声は `AVSpeechSynthesizer`（後で Irodori Core ML 版）
  で別系統から出す。

## 制作パイプライン（この VM で）

1. PMX モデル＋VMD モーションを用意する（リポジトリには含めない）。
2. 既存 Web 資産（`android/app/src/main/assets/web/`、three.js + MMDLoader）で
   ヘッドレス描画し、フレーム画像を書き出す。
3. `ffmpeg` で mp4 にエンコードする。検証済みコマンドの形：

```sh
ffmpeg -y -framerate 30 -i frame_%04d.png -c:v libx264 -pix_fmt yuv420p \
  -movflags +faststart idle.mp4
```

## この VM での準備状況（2026-11-29 14:23 JST に確認）

- 済み: `ffmpeg` 8.1.2 あり。540×960・30fps・H.264/yuv420p の
  テストエンコードに成功（3秒クリップを生成・検証済み）。
- 済み: three.js 0.160.0 をローカルへベンダリング済み（2026-11-29 15:24 JST）。
  `android/app/src/main/assets/web/vendor/` に `three.module.js`＋
  MMDLoader / MMDAnimationHelper / CCDIKSolver / MMDPhysics /
  mmdparser / TGALoader / MMDToonShader（計1.6MB、LICENSE同梱）。
  `index.html` の importmap を `./vendor/` 向きに切り替え済みで、
  WebView は初回読み込みで CDN に行かなくなった。ベンダー内の相対
  import が全て解決することも確認済み。なお MMDPhysics は Ammo.js
  グローバル前提だが、現状 `main.js` は physics:false のため未使用。
- 未: ヘッドレス描画用の Chromium / Playwright / Blender が無い。
  three.js の描画→フレーム書き出しは、ブラウザの導入が先に必要。
  - 追記（2026-11-30 に確認）: `/opt/meta-chromium/chrome` は Muse Browser
    専用で、汎用ヘッドレスとしては起動できない（`Hatch WebGL domain policy
    is required` で exit 13）。Playwright の Chromium ダウンロードも
    この環境では失敗した（`ECONNRESET`、準備中の egress 制限）。
    再試行する前に、ブラウザ導入の可否を別途確認すること。
- 未: `main.js` のモーションはスタブ（900ms の小さいホップ）のみで、
  VMD の読み込み・髪/服の物理は未実装。クリップ用の実モーション対応が必要。
- 未: モデルファイルが無い（`assets/model/` は `.gitkeep` のみ、
  `MODEL_URL` は `kafka.pmx` のプレースホルダ）。

## 決まっていないこと（片岡さんの判断が必要）

1. クリップに使うモデル：カフカの PMX のままか、別のモデルか。
   ※ 2026-11-29 に選んだアニメ風女性アバターは 2D 画像で、PMX ではない。
   マスコットをその姿に寄せるなら、その姿の PMX / VRM が別途必要。
2. PiP 窓の背景と縦横比：9:16 縦（既定案）か、16:9 横長か。背景の色・景色も。
3. モデルの配布規約：クリップに焼き込む＝モデルの映像化なので、改変・映像配布の
   可否を先に確認する（`PIP_IOS.md` §6 と同じ）。

## Mac が要る作業との切り分け

- このクリップ制作は Mac 不要。Mac + Xcode が要るのは Swift アプリの
  ビルド・署名・実機インストール（`PIP_IOS.md` §5）。
- Mac の有無は 2026-11-29 13:31 JST に質問済みで、未回答。
  クリップ制作はその回答を待たずに進められる。
