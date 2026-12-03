# AI 対 AI 計測ランナー（tools/sim）

プレイヤー不在で、AI 5機 対 AI 5機の試合を headless で自動実行し、勝敗・撃破数・撤退回数・パイルバンカー命中数などを集計する。Main シーン（HUD・入力・プレイヤー）は使わず、マップ・MatchManager・SquadRosterManager だけを組み立てる。試合ごとにワールドを作り直す。

## 実行

AGENTS.md の手順どおり `godot.ps1` 経由・headless・ログは `*>` で保存する。

```powershell
$env:GODOT_BIN = 'D:\Tool\Godot Engine - .NET\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe'
$skill = 'C:\Users\kent9\.gemini\config\skills\godot-game-dev'
$project = 'D:\Document\godot project\iron-mud-front'
& "$skill\scripts\godot.ps1" --path $project --script res://tools/sim/ai_match_sim.gd '--' --matches=10 --max-sec=240 --time-scale=8 *> sim.log
python "$skill\scripts\scan_godot_log.py" sim.log
```

`'--'` は引用符で囲む（裸の `--` は PowerShell が消費する）。

## オプション（`--名前=値`、または環境変数 `AI_SIM_*`）

| 引数 | 環境変数 | 既定 | 説明 |
|---|---|---|---|
| `--matches` | `AI_SIM_MATCHES` | 3 | 試合数 |
| `--max-sec` | `AI_SIM_MAX_SEC` | 480 | 1試合の最大シミュレーション秒。MatchManager 本来の制限（480秒）より短くすると、その時点で `SIM_TIMEOUT` の引き分けにする |
| `--time-scale` | `AI_SIM_TIME_SCALE` | 4 | 加速倍率（整数に丸める）。物理レートを 60×K、`Engine.time_scale` を K にして、1ティック 1/60 秒の刻みを保ったまま実時間あたりのティック数だけ K 倍にする。実測は 8 で約 3.5 倍速（CPU 律速） |
| `--mirror` | `AI_SIM_MIRROR` | 1 | 1: 両チームとも敵側の5機構成（assault/vanguard/striker/heavy/support）に統一。0: 味方は本番の4機＋5機目 vanguard（Q=self_repair, X=flare） |
| `--seed` | `AI_SIM_SEED` | 12345 | 乱数シード基準値（試合 i は seed+i） |
| `--tag` | `AI_SIM_TAG` | なし | 結果ファイル名の接頭辞 |
| `--wall-timeout` | `AI_SIM_WALL_TIMEOUT` | 1800 | 実時間の上限秒。超えると中断 |

## 出力

- 標準出力: 試合ごとの 1 行ログ、`AI_SIM_RESULT_JSON {...}`（集計 JSON）、日本語の要約。
- `tools/sim/results/*.json`（`.gitignore` 済み）: 設定、全試合の詳細、集計。
- 終了コード: 0 = 全試合を完走、1 = 未完走（セットアップ失敗・実時間超過など）。

集計項目: 勝者（team0 / team1 / draw）、終了理由（CORE_DESTROYED / GAUGE_DEPLETED / TIME_UP / SIM_TIMEOUT）、所要時間、各チームの撃破数・被撃破数（役割別の被撃破含む）、AI の撤退（`RETREAT_REPAIR` / `RETREAT_RESUPPLY` への遷移回数）、パイルバンカー（命中 = `sequence_finished(true)`、ミス = `sequence_finished(false)`、`dash_missed`、中断）、終了時のコア HP 率・ゲージ・保有プラント数。

## マップ非対称性の見方

既定の `--mirror=1` は両チーム同一構成なので、勝率が 50% から大きくずれればスポーン側・マップ配置の有利不利を疑える。試合数が少ないと誤差が大きい（10 試合で 70% 程度は偶然の範囲）。

## 本番コードとの関係

`SquadRosterManager` に計測用 export を追加している（既定は本番どおり）。

- `player_slot_as_ai`（既定 false）: true で味方5機目も AI(vanguard) にする。
- `mirror_enemy_roster`（既定 false）: true で味方も敵側と同一構成にする。
