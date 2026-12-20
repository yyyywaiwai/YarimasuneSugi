# YarimasuneSugi

[English](README.en.md)

<details>
<summary>やりますねぇスギ</summary>

王道を征くrootlessのTweak  
SpringBoardに降り立つメシア  
平均色で動画描くビースト  
彼こそがホームのイエスキリスト  
ちらつき絶えぬ薄暗い映像  
救うためにパレット組む女神  
アイコン隣接すべて許す包容  
いいよ！こいよ！ 画面包む抱擁  
さあ今この余白を10秒押そう  
そして音は鳴りホームは震える  
聖なる全面モザイクを受け入れ  
ダブルタップまで 好きな動画を見ろ  
お前やりますねぇスギ  
アプリアイコン！アプリアイコン！  
お前やりますねぇスギ  
アプリアイコン！アプリアイコン！  
お前やりますねぇスギ  
十秒プレイヤー 一生ホームの宝物  
一生ホームの宝物

</details>

iOSのホーム画面いっぱいにアプリアイコンを敷き詰め、好きな動画をアイコンのモザイクで再生するSpringBoard向けrootless Tweakです。動画の各セルの色に最も近いアイコンを選んで並べるので、同じアイコンが隣り合うこともあります。ホーム画面の余白を10秒間長押しすると再生が始まります。

## 動作仕様

再生を始めるには、BadAppleSBと同じくホーム画面の余白を10秒間長押しします。アイコン、ウィジェット、Dock、検索ボタン、ステータスバー領域への操作や、フォルダを開いている状態では反応しません。長押し中に編集モードへ入った場合は、再生開始と同時に解除します。

ホーム画面とAppライブラリのアイコンは`SBHIconManager`から取得します。ホーム画面に出ない非表示のシステムアプリ（プリントセンター、フィードバック、Field Testなど）は`SBApplicationController`と`LSApplicationWorkspace`で列挙し、`+[UIImage _applicationIconImageForBundleIdentifier:format:scale:]`でアイコンを取得します。LaunchServicesの汎用プレースホルダーと一致するアイコン、ほぼ透明なアイコン、単色だけの空白アイコンは除き、複数のアプリで同じ絵柄のアイコンは1つにまとめます。取得結果はSpringBoardの起動中キャッシュします。

アイコンごとに平均色（Oklab）と色のばらつきを求め、色とアイコンを対応付けるRGB各5bitのルックアップテーブルを再生開始時に作ります。「明るさを再現」がオンのときは、各アイコンを6段階の不透明度で表示した色も候補に加え、暗い部分を薄いアイコンで表します。前フレームのアイコンとの差がわずかなら切り替えず、ちらつきを抑えます。ルックアップテーブルには色の近い順に8種類のアイコンを持たせ、「同じアイコンの隣接」を100%未満にすると、上下左右に同じアイコンがあるほど候補の点数を下げて別のアイコンを選びます。

動画は`AVPlayer`で音声付きで再生し、`AVPlayerItemVideoOutput`から縮小済みのBGRAフレームを受け取ります。`CADisplayLink`ごとに各セルの平均色を求め、変わったセルの`CALayer`だけを更新します。動画の`preferredTransform`（縦撮りの回転）も反映します。

正方形のセルで画面を構成し、画面の長辺に並べる数を設定で選べます。動画はAspect Fillで敷き詰め、はみ出した部分は見切れます。向きが「自動」のときは、横長の動画を画面上辺（ノッチ側）が左になる横向きで、縦長の動画を縦向きで表示します。再生中はアイコン、Dock、ステータスバーを隠します。

ダブルタップ、画面ロック、カバーシートの表示、ホーム画面からの遷移、動画の終了のいずれかで再生を終え、元のホーム画面に戻ります。

## 設定

「設定」アプリの「YarimasuneSugi」で変更できます（英語・日本語に対応し、デフォルト言語は英語です）。「有効」の切り替えはすぐに反映され、その他の項目は次回の再生から反映されます。

| 項目 | 内容 |
|---|---|
| 有効 | オフにすると長押ししても再生しません |
| 再生する動画 | 追加した動画から選びます。未選択のときや選んだ動画が消えたときは、フォルダ内の先頭の動画を再生します |
| ファイルから動画を追加… / 写真から動画を追加… | 選んだ動画を`/var/mobile/Library/YarimasuneSugi/Videos`へコピーし、再生する動画に設定します |
| 選択中の動画を削除 | 選択中の動画をフォルダから削除します |
| アイコンの細かさ | 画面の長辺に並べるアイコンの数（粗い 40 / 標準 56 / 細かい 72 / 極細 96） |
| 同じアイコンの隣接 | 同じアイコンが隣り合うのをどこまで許すか（0〜100%、5%刻み）。100%では色の近さを最優先し、下げるほど色が多少ずれても隣とは別のアイコンを選びます |
| 向き | 自動 / 縦 / 横 |
| 明るさを再現 | 暗い部分のアイコンを薄く表示します |

ファイルマネージャーで`/var/mobile/Library/YarimasuneSugi/Videos`に動画（`mp4` / `m4v` / `mov` / `3gp`）を直接置いても選べます。

動画を1本も追加していない状態で長押しすると、ホーム画面の中央に「再生する動画がありません」と表示して再生しません。動画を読み込めないときや、アイコンを取得できないときも同様にエラーを表示します。

## 動作確認済みの環境

- **iPhone 12 mini**（`iPhone13,1` / iOS 17.0 ビルド`21A329` / Dopamine rootless / ElleKit）

パッケージの依存条件は`mobilesubstrate (>= 0.9.5000)`、`preferenceloader`、`firmware (>= 15.0)`です。iPhone 12 miniでの1フレームあたりの描画時間（リリースビルド）は、標準で約4ms、極細で約9msでした。

BadAppleSBと同じ発動操作を使うため、`com.yyyywaiwai.badapplesb`を`Conflicts`に指定しています。BadAppleSBがインストールされている環境では、どちらか一方だけを入れてください。

## インストール

SileoかZebraにリポジトリ`https://repo.yyyywaiwai.com/`を追加し、そこからYarimasuneSugiをインストールしてください。以降の更新もパッケージマネージャーから受け取れます。

- 端末で[repo.yyyywaiwai.com](https://repo.yyyywaiwai.com/)を開き、「Sileo に追加」をタップします。Zebraを使う場合は、右の▼から「Zebra に追加」を選びます。
- または、SileoかZebraの「ソース」タブで「+」をタップし、`https://repo.yyyywaiwai.com/`を入力します。

パッケージに動画は含めていません。インストール後に「設定」アプリの「YarimasuneSugi」から動画を追加してください。

## ビルドと手動インストール

Theos環境と、[theos/sdks](https://github.com/theos/sdks)の`iPhoneOS16.5.sdk`（設定バンドルが`Preferences.framework`にリンクするため、PrivateFrameworksを含むSDKが必要）が必要です。SDKは`$THEOS/sdks/`に置いてください。環境変数`THEOS`が未設定のときは`~/theos`を参照します。`arm64e`には[iOS 14以降のABIに対応したツールチェーン](https://theos.dev/docs/arm64e-deployment)を使ってください。`make package`はdylibのABIを検査し、旧ABI（`arm64e.old`）を検出するとパッケージの作成を中止します。

```bash
make clean package FINALPACKAGE=1
```

`packages/`に出力された`.deb`を端末へ転送してインストールし、SpringBoardを再読み込みしてください。

```bash
dpkg -i com.yyyywaiwai.yarimasunesugi_0.1.0_iphoneos-arm64.deb
sbreload
```

`v<バージョン>`のタグをpushすると、GitHub Actionsがパッケージをビルドしてリリースに添付し、[yyyywaiwai Repo](https://repo.yyyywaiwai.com/)に公開します。

## ファイル構成

| パス | 役割 |
|---|---|
| `.github/workflows/ci.yml` | GitHub Actionsでのビルドとリリースの設定 |
| `Makefile` | Theosビルド設定（rootless・`arm64` / `arm64e`・SDK 16.5・iOS 15.0ターゲット）。ABI検査も行います |
| `control` | Debianパッケージのメタデータ |
| `YarimasuneSugi.plist` | フック対象（`com.apple.springboard`）のフィルタ |
| `src/Tweak.x` | `SBHomeScreenViewController`、`SBHomeScreenController`、`SBIconController`へのLogosフック |
| `src/YSController.h` / `.m` | 設定変更通知の監視、パレットキャッシュ、再生ライフサイクルの全体制御 |
| `src/YSHomeScreenBridge.h` / `.m` | 長押し判定・タッチ除外、編集モード解除、ホーム画面・Dock・ステータスバーの退避と復元、エラートースト表示 |
| `src/YSVideoSession.h` / `.m` | 動画トラックの検証、`AVAudioSession`の切り替えと復元、`AVPlayer` / `AVPlayerItemVideoOutput`・`CADisplayLink`によるフレーム配信 |
| `src/YSIconLibrary.h` / `.m` | 全アプリのアイコン収集、空白・重複アイコンの除外、キャッシュ |
| `src/YSIconPalette.h` / `.m` | アイコンの平均色計算、色→アイコンのルックアップテーブル |
| `src/YSMosaicView.h` / `.m` | 回転・反転の座標変換とグリッド配置、フレームのセル平均色計算、`CALayer`の更新 |
| `src/YSPrivate.h` / `YSShared.h` / `YSLog.h` | SpringBoard内部クラスの宣言、Tweak・設定で共有する設定・動画一覧ヘルパー、ログ出力 |
| `prefs/` | PreferenceLoader用の設定バンドル。`YSPercentSliderCell.m`は値を「NN%」で表示する5%刻みのスライダーです |
| `scripts/check_abi.py` | パッケージ作成前にdylib・設定バンドルのABIを検査するスクリプト |

## 注意事項

iOS 17.0以外のOSや他の脱獄環境では、SpringBoard内部のクラス構造の違いにより動作しない場合があります。音声は端末の音量設定に従って再生されるため、再生前に音量を確認してください。写真から追加する動画はコピーして保存するため、長い動画ほど容量を使います。

## ライセンス

[MIT License](LICENSE)
