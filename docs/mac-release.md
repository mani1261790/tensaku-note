# Mac版のビルド・配布

## アイコン

`Native/Resources/AppIcon.icon` をIcon Composerで開いて編集する。紙・文字の行・添削線の三層。Xcodeが現行OSのLiquid Glassアイコンと旧OS用画像を生成する。

Icon Composer付属CLIでDefault / DarkをPNGへ書き出して確認できる。

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  Native/Resources/AppIcon.icon --export-image --output-file /tmp/tensaku-icon.png \
  --platform macOS --rendition Default --width 1024 --height 1024 --scale 1 --design-generation 26
```

## 更新設定

Sparkle 2.10.1を固定。取得スクリプトでSHA-256を検証する。公開鍵とHTTPS appcast URLのみInfo.plistへ格納する。秘密鍵はmacOS Keychainに保持し、GitやZIPへ含めない。

```sh
Native/Vendor/Sparkle/bin/generate_keys --account net.liberka.TensakuNote
python3 scripts/configure-updates.py --feed 'https://github.com/mani1261790/tensaku-note/releases/latest/download/appcast.xml' --public-key 'PUBLIC_KEY'
```

設定が無いビルドではSparkleを開始せず、アプリメニューに手動更新の説明を出す。自動チェックは設定可能だが、無断の自動インストールは既定で無効。更新機能はPDFを送信しない。Sandboxは保持し、SparkleのInstaller/Downloaderサービスと限定したMach lookup例外を使用する。

## リリース手順

1. Info.plistの表示バージョンとビルド番号を増加させる。
2. `scripts/test-mac.sh` を実行する。
3. `TENSAKU_SIGN_IDENTITY='Developer ID Application: …' scripts/build-mac.sh` で署名する。証明書は環境ごとに指定する。
4. `ditto -c -k --sequesterRsrc --keepParent 'output/添削ノート.app' output/releases/TensakuNote-VERSION.zip` でZIP化し、自分のnotarytool Keychainプロファイルを使ってAppleへ公証提出する。
5. Acceptedを確認後、`xcrun stapler staple 'output/添削ノート.app'` を実行し、ZIPを再作成する。`codesign --verify --deep --strict`、`spctl --assess --type execute`、`xcrun stapler validate` を確認する。
6. 同じバージョンのZIPを変更せず、`generate_appcast --account net.liberka.TensakuNote --download-url-prefix https://github.com/mani1261790/tensaku-note/releases/download/vVERSION/ output/releases` でEd25519署名入りappcastを作る。作成ディレクトリには今回配信するアーカイブだけを置く。
7. GitHub ReleaseにZIPとappcast.xmlを添付する。配信URLから取得できること、サイズ・SHA-256・Ed25519署名が一致することを確認する。

公開先の `latest` が旧版のままにならないよう、リリースの下書きに両ファイルを添付した上で最新版として公開する。次のコマンドで、旧版アプリが参照するフィードからZIPを取得し、公開鍵による署名、サイズ、ローカルのZIPとの完全一致を検証できる。

```sh
swift scripts/verify-update.swift '/Applications/添削ノート.app' output/releases/0.2.4/TensakuNote-0.2.4.zip
```

この検証はアプリを置き換えない。最新版検出の確認には、旧版のSparkleから更新を照会する。

公開ソースは秘密鍵・公証資格情報・ユーザーPDFを含めない。Icon ComposerのGUI確認や実アプリ操作が未完了のときは、CLIによる画像出力・ビルド・自動テストと区別して報告する。

## 参照

- [Apple: Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
- [Sparkle: Setup](https://sparkle-project.org/documentation/)
- [Sparkle: Sandboxing](https://sparkle-project.org/documentation/sandboxing/)
- [Sparkle: SwiftUI setup](https://sparkle-project.org/documentation/programmatic-setup/)
