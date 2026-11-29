# 作業者向けガイド（Iron Mud Front）

## 最初に読むもの

- [README](README.md): プロジェクト概要とディレクトリ構成
- [設計仕様書](docs/DESIGN_SPEC.md): コア仕様と受け入れ基準（AC-01〜AC-06）
- [開発WBS](docs/WBS.md): フェーズごとのマイルストーンとタスク一覧

## Godot の版と実行ファイル

- 版: Godot 4.7.2 (.NET / Forward Plus / Jolt Physics / GDScript)。Windows は console 版を使う（出力がログに届く）。
- 実行ファイル: `$env:GODOT_BIN = 'D:\Tool\Godot Engine - .NET\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe'`
- スキルの置き場所: `C:\Users\kent9\.gemini\config\skills\godot-game-dev`

## 起動と排他

Godot は PC 全体で同時に 1 本、検査は必ず headless。同時起動は `.godot/` の生成物を壊すため、`godot.ps1` を通して実行する。

```powershell
$skill = 'C:\Users\kent9\.gemini\config\skills\godot-game-dev'
$project = 'D:\Document\godot project\iron-mud-front'
& "$skill\scripts\godot.ps1" --path $project <引数>
```

## 検査コマンド（終了コードとログの両方で判定。0 以外は失敗）

| 段階 | コマンド |
|---|---|
| インポート | `& "$skill\scripts\godot.ps1" --path $project --import` |
| コンパイル | `& "$skill\scripts\godot.ps1" --path $project --script res://compile_check.gd *> compile.log` 続けて `python "$skill\scripts\scan_godot_log.py" compile.log` |
| 起動確認 | `& "$skill\scripts\godot.ps1" --path $project --quit-after 5 *> boot.log` 続けて `python "$skill\scripts\scan_godot_log.py" boot.log` |
| 単体テスト | `& "$skill\scripts\godot.ps1" --path $project --script res://runner.gd *> test.log` 続けて `python "$skill\scripts\scan_godot_log.py" test.log` |

- ログは `*>` で保存する（`>` だと標準エラー出力の `ERROR` / `SCRIPT ERROR` が欠落する）。
- 初回およびアセット・`class_name` 追加後は、他の検査より先に `--import` を実行する。
- `*.log` はコミットしない。

## 設計・実装ルール

- プレイヤーとAI機体は原則同じ機体コントローラ・ダメージ・部位破損・弾薬ルールを共有する（操作入力の供給元だけがプレイヤー入力かAIか）。
- `.uid` ファイルおよび `.import` ファイルは対応するアセット・スクリプトと一緒に管理する。
- 報告では「実施した検証と終了コード」と「未実施の項目と理由」を明確に分ける。静止画を動作・操作の確認として扱わない。
