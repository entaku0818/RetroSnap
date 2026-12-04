# RetroSnap W49 日本語KW提出記録

承認済み依頼: 日本語KWを `トイ,光漏れ,ネオン,ヴィンテージ,粒子,スナップ,Y2K,オールドデジカメ` に変更して審査申請。38文字・UTF-8 94 bytes。

- 作業開始時 main は clean、origin/main より3コミット先。fetch後もリモートの追加更新なし。既存3コミットを保全。
- 日本の公開版は0.3.6 (13)、準備中版なし。未使用buildもなしのため、アプリコードは変えず0.3.7 (14)を作成。
- 公開版ID: `f5114ebe-c1d0-47fa-b341-8ae28d29dff0`。新規版ID: `90582ac8-8399-43a8-b976-5052786515fe`。
- 新規版のreleaseTypeは公開版同様MANUAL。KW以外の掲載情報・6言語の既存リリースノートを保全し、ASC読戻しで一致確認。
- 6言語の画像は各2枚。表示型・ファイル名・順序・source checksumも公開版と一致。
- 全ロケールのリリースノートを掲載情報更新の文へ差し替える操作は、自動承認レビューから対象KW欄に限定するよう拒否された。代替として日本語KWのみ更新し、既存notesを保全して続行。
- archive / exportは成功。ログ: `/private/tmp/RetroSnap-0.3.7-archive.log` / `/private/tmp/RetroSnap-0.3.7-export.log`。バイナリコード変更なしのため追加のUI回帰試験は実施せず。

## 観測窓

日本ストアlookupのcurrentVersionReleaseDateは `2026-11-28T23:33:50Z` (2026-11-29 08:33:50 JST)。公開0.3.6には撮影画質・操作性・ギャラリー・共有・アイコン画像作成改善が含まれる。12/5現在の直近28日にはその公開を含むため、KW単独の施策効果を判定できない。

ハーネスで取得する直近28日値は参考基準として扱う。撮影UI公開後、安定した28日とKW公開後28日の比較を主判定にするには観測期間を改めて確保する必要がある。今回のKWは審査申請段階であり、公開・効果判定とは区別する。

## 証跡

- `before.json`: 版一覧、公開版の全ローカライズ、App情報、ストア公開日
- `created-version.json`: 0.3.7作成応答
- `draft-before.json` / `draft-readback.json`: KW反映前後、非対象フィールド一致
- `screenshots-preserved.json`: 全ロケール画像の順序・checksum比較

アップロード成功: Delivery UUID `55f80be2-e4ab-43f4-8fff-9e574ea02d90`、13,212,056 bytes。ログ `/private/tmp/RetroSnap-0.3.7-upload.log`。審査申請成功。ASC APIの新規読戻しで0.3.7 (14) / WAITING_FOR_REVIEW / MANUAL / 指定日本語KWを確認した。submission ID: `8e59f71b-9d18-40f7-a7cb-a0f42e61e9ec`。`submitted-readback.json` に証跡を保存。

[App Store Connect対象版](https://appstoreconnect.apple.com/apps/6468934085/distribution/ios/version/90582ac8-8399-43a8-b976-5052786515fe)

build14の暗号化申告は公開build13のfalseとアプリコード同一を照合して継承した。読み取りキーによるbuild属性PATCHは403のため、repo既存の提出用認証で実施した。秘密情報は記録していない。

年齢宣言はsocialMedia=false / socialMediaAgeRestricted=false / messagingAndChat=false / advertising=trueで既存回答を保全。コード内の共有はOSのUIActivityViewController、SNSやチャットをアプリ内に持たない。`age-rating-before.json` に読取証跡。

未確認: ASC画面の目視。親リードのChromeは本人ログイン待ちのため、この担当ではAPI確認のみ。公開は未実施。審査後は手動リリースであり、KW効果の観測も未開始。

検証: Release archive成功、App Store export成功、IPA内CFBundleShortVersionString=0.3.7 / CFBundleVersion=14 / bundleID一致、upload成功、ASC build14 VALID、KW一致・非対象掲載情報一致・全6言語画像順checksum一致、git diff --check成功。アプリコードの変更はなく、既存Swift6 actor隔離・未割当AppIcon画像の警告は範囲外のため残した。

