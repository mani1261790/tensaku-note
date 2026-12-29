# Mac版のビルド・配布

## アイコン

Mac版とiPad版は `Native/Resources/AppIcon.icon` を共有する。Icon Composerで「ひと筆」のペン軸（Lacquer）、ペン先（Nib）、朱線（Ink）を編集できる。紙の輪郭は描かず、背景全体を原稿に見立てる。Xcodeが現行OSのLiquid Glassアイコンと旧OS用画像を生成する。

Icon Composer付属CLIでDefault / DarkをPNGへ書き出して確認できる。

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  Native/Resources/AppIcon.icon --export-image --output-file /tmp/tensaku-icon.png \
  --platform macOS --rendition Default --width 1024 --height 1024 --scale 1 --design-generation 26
```

## 識別子の変更

0.2.5（ビルド7）からMac版とiPad版のBundle IDは `io.github.mani1261790.TensakuNote`。変更する場合は `Native/create_project.py` から再生成し、両プラットフォームの検査も更新する。SparkleのMachサービス名にはビルド済みアプリのIDを使う。

0.2.4以前のMac版には[案内のみの更新](https://sparkle-project.org/documentation/publishing/)を表示し、リリースページから一度だけ手動で入れ替えてもらう。旧版から最新版に直接移る場合に備えて、今後も `--informational-update-versions '<7'` と `--link` を指定する。ビルド7以降同士は通常の更新を使う。

## 更新設定

Sparkle 2.10.1を固定。取得スクリプトでSHA-256を検証する。公開鍵とHTTPS appcast URLのみInfo.plistへ格納する。秘密鍵はmacOS Keychainに保持し、GitやZIPへ含めない。

`SPARKLE_ACCOUNT` には署名鍵を登録したときのキーチェーンのアカウント名を指定する。このプロジェクトでは0.2.4のBundle IDに対応する既存鍵を引き続き使う。以下の鍵生成と公開鍵の設定は初回のみ行う。

```sh
Native/Vendor/Sparkle/bin/generate_keys --account "$SPARKLE_ACCOUNT"
python3 scripts/configure-updates.py --feed 'https://github.com/mani1261790/tensaku-note/releases/latest/download/appcast.xml' --public-key 'PUBLIC_KEY'
```

設定が無いビルドではSparkleを開始せず、アプリメニューに手動更新の説明を出す。自動チェックは設定可能だが、無断の自動インストールは既定で無効。更新機能はPDFを送信しない。Sandboxは保持し、SparkleのInstaller/Downloaderサービスと限定したMach lookup例外を使用する。

## 作業用アプリの扱い

- ビルド確認には `scripts/build-mac.sh --check` を使う。実行する場合はXcodeの共有スキーム `TensakuNote` を使う。Debug・Releaseの実行用アプリはXcodeのキャッシュ内で別々に上書きし、ビルド後と実行終了後に開発用のパスだけをLaunch Servicesから登録解除する。
- `scripts/build-mac.sh` は署名後に `output/TensakuNote.zip` を置き換える。署名に失敗した場合は前のZIPを保持する。公証前のZIPは配信しない。
- `python3 scripts/test-mac-packaging.py` は一時フォルダでDebugビルド、アドホック署名での連続ビルド、署名失敗時の後片付けとZIPの保護を検査する。事前に `scripts/fetch-sparkle.sh` を実行しておく。

## リリース手順

1. `Native/Info.plist` の表示バージョンとビルド番号を増やし、`scripts/test-mac.sh` を実行する。
2. Developer ID証明書が複数ある場合は `TENSAKU_SIGN_IDENTITY` に対象を指定する。`NOTARY_PROFILE` は自分のnotarytoolキーチェーンプロファイル名を指定する。
3. 次の手順で署名、公証、チケットの添付、Gatekeeperの検査まで行う。成功するとバージョン別の配布用ZIPが残る。既存の配布用ZIPは上書きしない。

```sh
scripts/build-mac.sh --notarize "$NOTARY_PROFILE"
```

4. 完成したZIPを変更せず、Sparkleの既存鍵で更新情報を作る。

```sh
version=$(plutil -extract CFBundleShortVersionString raw -o - Native/Info.plist)
release="output/releases/$version"
Native/Vendor/Sparkle/bin/generate_appcast --account "$SPARKLE_ACCOUNT" \
  --link https://github.com/mani1261790/tensaku-note/releases/latest \
  --informational-update-versions '<7' \
  --download-url-prefix "https://github.com/mani1261790/tensaku-note/releases/download/v$version/" "$release"
```

5. GitHub Releaseの下書きにZIPとappcast.xmlを添付し、最新版として公開する。次のコマンドで公開先の署名、サイズ、ローカルZIPとの完全一致、アプリの署名、公証チケットを確認する。展開先は一時フォルダで、検査後に片付ける。

```sh
swift scripts/verify-update.swift '/Applications/添削ノート.app' "$release/TensakuNote-$version.zip"
```

6. 検査だけではインストール済みアプリは変わらない。このMacの更新にはアプリの「アップデートを確認…」を使う。手動更新が必要なら書類を保存して終了し、検証したZIPから `/Applications/添削ノート.app` を置き換える。旧版の保管にはバージョン別の配布ZIPを使う。作業フォルダに旧版や確認用の `.app` を残さない。

公開ソースは秘密鍵・公証資格情報・ユーザーPDFを含めない。Icon ComposerのGUI確認や実アプリ操作が未完了のときは、CLIによる画像出力・ビルド・自動テストと区別して報告する。

## 参照

- [Apple: Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
- [Sparkle: Setup](https://sparkle-project.org/documentation/)
- [Sparkle: Sandboxing](https://sparkle-project.org/documentation/sandboxing/)
- [Sparkle: SwiftUI setup](https://sparkle-project.org/documentation/programmatic-setup/)
