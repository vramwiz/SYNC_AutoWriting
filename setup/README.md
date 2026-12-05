# SYNC_AutoWriting のZIP配布

現在の配布版は **v1.0.2** です。[配布ZIPをダウンロード](https://github.com/vramwiz/SYNC_AutoWriting/releases/download/v1.0.2/SYNC_AutoWriting.zip)

`make_release_zip.bat`を実行すると、ビルド済みの`SYNC_AutoWriting.auf2`を`SYNC_AutoWriting.zip`へ梱包し、`SYNC_AutoWriting.catalog.json`の末尾バージョンへ実物のXXH3-128を設定します。

## 作成前の準備

- Win64 Release構成の本体を用意します。標準の参照先は`C:\ProgramData\aviutl2\Plugin\SYNC_AutoWriting`です。
- 正式バージョンは**v1.0.0**から記録します。更新時は新しいバージョンをJSONの`version`配列の末尾に追加し、本体の表示・ファイル情報・公開タグをそろえます。`release_date`は実際の公開日を指定します。
- ハッシュ計算には[xxHash公式v0.8.4のWindows版](https://github.com/Cyan4973/xxHash/releases/download/v0.8.4/xxhsum_win64_v0_8_4.zip)の`xxhsum.exe`を使用します。`Win64\Dependencies\xxHash-0.8.4\xxhsum.exe`へ配置するか、PATHへ登録します。

```bat
setup\make_release_zip.bat
```

参照先を明示する場合:

```bat
setup\make_release_zip.bat -ReleaseDirectory "D:\Release\SYNC_AutoWriting" -XxhsumPath "D:\Tools\xxhsum.exe"
```

バッチは本体の製品名・ファイル情報のバージョンとJSONの末尾バージョンを照合します。正式バージョンに対応するRelease本体で、製品名とバージョンが一致するときにZIPとJSONを更新します。

## ZIPの内容

```text
SYNC_AutoWriting/
  SYNC_AutoWriting.auf2
  README.md
  LICENSE
  COMPONENT_NOTICES.md
  ThirdParty/
    LICENSE.CC-BY-SA-3.0.txt
  Data/StrokeReference/
    StrokeReference.bin
    NOTICE.md
    Manifest.json
    UPSTREAM-NOTICE.txt
    UPSTREAM-LICENSE.txt
```

同梱READMEはプロジェクトルートの`README.md`から生成します。画像・GIFとZIP外の開発資料へのリンクは、その公開バージョンのGitHubタグを参照します。10ファイルすべてをJSONのアンインストール対象へ登録します。

参照データはCC BY-SA 3.0です。AUF2には同一データを埋め込み、実行時はその不変のコピーを使います。配布ZIPの`.bin`は再利用・改変できる独立したデータです。梱包時には`.bin`の全バイトがAUF2へ埋め込まれていることも確認し、異なるデータや変更前のAUF2との混在を拒否します。

作成後はZIPの内容・本体のバージョン・JSONの公開日を確認します。GitHubリリースには同じバージョンのタグを指定し、`SYNC_AutoWriting.zip`を添付します。カタログJSONはリポジトリの`setup`に置きます。
