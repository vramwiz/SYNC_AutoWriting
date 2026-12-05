# ライセンスと共通基盤の由来

自動筆記（SYNC_AutoWriting）: Copyright (c) 2026 VRAMの魔術師

ソースコードは参照元と同じGNU General Public License v3.0（GPL-3.0-only）です。全文は [LICENSE](LICENSE)。

AviUtl2との接続には、VRAMの魔術師が作成したDelphi用SDKを使用しています。

## 継承元

- **SYNC_WeatherFX**: プロジェクト、Win64ビルド設定・イベント、DLL公開関数、SDK型定義、項目登録処理、作業規則の直接の参照元。天気演出本体・画像は含みません。
- **SYNC_AquaFX / SYNC_ParticleFX / SYNC_Mine / SYNC_PhotoShot / SYNC_Nicomea**: 参照元を経由した共通基盤とビルド構成の由来。
- **Syncroh2 / SYNC_Lyrics**: `PluginFilterTable.pas` の登録処理の由来。
- **Aul2AudioFilter**: 編集APIで標準項目へ反映する方式の由来。
- **SYNC_Hand**（同作者、GPL-3.0-only、コミット `8678454f51d1bf7cfb31a08e0b49a7e98ae4634b`）: `Source/Hand` の3Dメッシュ生成・表面の細部・指の変形処理の由来。自動筆記用に、骨の方向を渡して握り姿勢を生成する処理を追加しています。
- **AviUtl2PluginLib / SYNC_Mine**（同作者、GPL-3.0-only）: `Source/Lib/HorizontalTrackBar` の設定画面用スライダー。元になった RhythmControls のMITライセンスは下記を参照してください。

setupの配布処理はWeatherFXを参照して継承し、SYNC_AutoWriting用に製品名・パス・カタログとバージョン検証を変更しています。

文字中心線の細線化にはZhang-Suenの2段階削除条件を独自実装しています。外部実装のソースコード・学習モデルは同梱していません。

## 書き順参照データ

かな176文字は[KanjiVG](https://kanjivg.tagaini.net/)（Copyright © 2009–2026 Ulrich Apel）を元にした[fude-kana-data](https://github.com/karimghezali/fude-kana-data)（Karim Ghezali公開）から変換しています。英数字62文字はVRAMの魔術師が代表的な印刷体の筆記順として新規作成しています。

変換済みデータとAUF2に埋め込んだ同一データは**CC BY-SA 3.0**です。コードのGPL-3.0-onlyとは分離して扱います。出典、固定コミット、再サンプリング・量子化・内部形式への変換の内容は[Data/StrokeReference/NOTICE.md](Data/StrokeReference/NOTICE.md)、元の表示は同フォルダーの`UPSTREAM-NOTICE.txt`と`UPSTREAM-LICENSE.txt`、ライセンス全文は[ThirdParty/LICENSE.CC-BY-SA-3.0.txt](ThirdParty/LICENSE.CC-BY-SA-3.0.txt)です。配布ZIPには自由に取り出して利用できる同一の`StrokeReference.bin`を同梱し、追加の利用制限は設けません。原著者が本プラグインを推奨していることを意味しません。

Delphi RTL/VCLとWindows GDIを使用します。フォント、AviUtl2本体、Delphi開発環境、外部のペン画像は同梱しません。

設定画面にはDelphi 37.0付属のVCLスタイル「Windows Modern Dark」（Embarcadero）を使用し、AUF2のリソースへ組み込んでいます。スタイルの参照元はRAD Studioの `Styles/WindowsModernDark.vsf` です。

## RhythmControls

```text
MIT License

Copyright (c) 2026 VRAMの魔術師

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
