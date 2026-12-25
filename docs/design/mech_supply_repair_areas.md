# 回復エリア・補給エリア メカ構造＆アニメーション設計書

## 1. 目的とコンセプト
- 現状の `PlantSupplyStation`（プラント付設・修理/弾薬換装ステーション）と `SupplyRepairZone`（ベース大型複合整備パッド）は、静的な箱・円柱・色切替ライトのみで機械的な機構や動きがない。
- 本作『Iron Mud Front』（『装甲騎兵ボトムズ』×『ボーダーブレイク』：泥と鉄・油圧・硝煙・実弾の無骨な重工業ミリタリー）の世界観に合わせ、**ATの進入・占有・所有権変化に連動して物理的な機械機構が唸りを上げて稼働するメンテナンス・ベイ**へ改造する。

## 2. 共通技術方針・制約（厳守）
1. **既存ロジック・API・シグナル・判定範囲の完全維持**
   - `PlantSupplyStation`: `station_radius = 4.2m`、FIFO 1機専有、`occupant_changed` / `station_owner_changed`、全 public メソッドを維持。
   - `SupplyRepairZone`: `zone_radius = 8.0m`、複数機同時サービス、`mech_entered_zone` / `mech_exited_zone` / `mech_serviced`、全 public メソッドを維持。
   - `tests/test_map_visuals.gd` の契約維持: `SupplyRepairZone` の `IndustrialDetails` 配下は子数 `>= 8`、`RepairGantryBeam`・`AmmoSupplyRack`・`ServiceLight` (`OmniLight3D`) を必ず維持。
2. **追加オブジェクトに物理コリジョン（`StaticBody3D` 等）を付けない**
   - ATのローラー滑走・四脚移動がアームやクランプに引っかかってスタックしないよう、すべての追加メカ機構はビジュアル専用（`Node3D` / `MeshInstance3D` 等）とする。
3. **環境テクスチャ自動適用への準拠**
   - `IndustrialRuinsMap.gd` は `_ready()` で子孫 `MeshInstance3D` のマテリアル `resource_name` を見てトライプラナーテクスチャを自動適用する。
   - 新規メカパーツの共通マテリアルには以下の `resource_name` を付与すること：
     - `mat_env_steel`（ガンメタル鋼鉄フレーム・アーム・レール）
     - `mat_env_rust`（錆鉄タンク・弾薬クレート・配管）
     - `mat_env_hazard`（安全トラ柄バンパー・クランプ爪・可動部警告帯）
     - `mat_env_concrete`（基礎コンクリート）
     - 油圧ピストンロッド等は金属光沢クローム調（`metallic = 0.88`, `roughness = 0.24`, `resource_name = "mat_mech_chrome"`）にして質感対比を出す。
4. **テスト用非 `Node3D` ダミー耐性**
   - 既存テストの一部は素の `Node` を `register_mech()` に渡す場合がある。ターゲット座標取得時は必ず `if mech is Node3D and mech.is_inside_tree():` を確認し、非 `Node3D` の場合は施設ローカル中央上空（`to_global(Vector3(0.0, 1.8, 0.0))`）へフォールバックすること。
5. **Headless 安全性・リソースリークゼロ**
   - `DisplayServer.get_name() == "headless"` のときは 3D オーディオを再生しない（`stream` 未設定または `play()` 抑止）。
   - `_exit_tree()` で全 `AudioStreamPlayer3D` を必ず `.stop()` し、全 `CPUParticles3D` を `emitting = false` にする。
6. **アニメーション方式とパフォーマンス**
   - プロジェクト規約に合わせ `_process(delta)` によるプロシージャル駆動（`AnimationPlayer` / `Tween` 不使用）。
   - 全8基（プラント6＋ベース2）が同時稼働しても負荷が跳ねないよう、`CPUParticles3D` は粒数 10〜36 程度に抑え、非稼働時は `emitting = false`。追加 `OmniLight3D` は `shadow_enabled = false` で非稼働時 `light_energy = 0.0`。

## 3. モジュールA: `PlantSupplyStation`（プラント付設ステーション）
- **持ち分ファイル**:
  - `scripts/battlefield/PlantStationMechRig.gd`（新規 `class_name PlantStationMechRig extends Node3D`）
  - `scripts/battlefield/PlantSupplyStation.gd`
  - `scenes/battlefield/PlantSupplyStation.tscn`
  - `scripts/audio/ProceduralSfxFactory.gd`（`create_mech_loader_loop()`, `create_hydraulic_clamp()` 追加）
  - `tests/test_plant_station_mech_rig.gd`（新規）
- **共通メカ構造（両タイプ）**:
  - **強化デッキ＆油圧ロッククランプ×4基**: 8角デッキの4隅から斜め内向きに配置された油圧ガイドクランプ。待機時は開いて格納、AT占有時に内向きへスライド＋爪が立ち上がってロック（展開率 `clamp_deploy` 0→1 で滑らか補間）。
  - **回転警告パトライト×2基**: 左右柱上部の `StatusLampL/R` 周辺に金属ガードケージ＋内部回転ビーコンローターを設置。中立時は停止・消灯、待機時は低速回転、占有稼働時は高速回転＆強発光。
  - **強化トラス門型ガントリー**: 斜め補強ブレース、上部走行レール、配管ダクト、制御盤ボックス、排気蒸気ベント（`CPUParticles3D`）。
  - **ステータスリング＆アイコンの動的演出**: 待機時は緩やかな脈動、稼働時は強調パルス。
- **`TYPE_REPAIR`（修理ステーション）専用リグ — 「双腕ガントリー溶接リペアベイ」**:
  - **天井走行キャリッジ＆走査スキャンライトバー**: 上部レールを左右スライドし、修理中は緑〜アンバーのスキャン光バーが上下スイープ。
  - **左右2関節IK溶接アーム×2基**（`MaintenanceRobotArm.gd` と同系の解析2関節IK＋状態機械 `STOWED / MOVING / APPROACHING / WELDING / COOLDOWN`）:
    - 占有AT（`_occupant`）の周辺複数ポイント（胴体・左右肩・脚部）へ交互にアプローチし、溶接ジッター動作。
    - 溶接中のみノズル先端から **火花パーティクル（`CPUParticles3D`）＋溶接白煙＋フリッカー青白アーク光（`OmniLight3D`）＋アークコア発光**。
    - 支柱下部ベントから周期的に白蒸気パフ。
- **`TYPE_AMMO_LOADOUT`（弾薬・換装ステーション）専用リグ — 「弾薬クレーン＆自動装填コンベア」**:
  - **天井弾薬クレーントロリー＆伸縮ホイスト**: 梁下レールを移動し、ワイヤーケーブル＋マグネットグラップル＋吊り下げ弾薬ポッドが昇降＆微揺れ。
  - **左右回転ドラムマガジン×2基**: 6連シリンダー式弾薬ドラム。補給中はラチェット感のあるステップ回転（間欠回転）でガチャン・ガチャンと送弾。
  - **弾薬コンベア＆循環クレート**: 支柱側からAT側へ複数の弾薬箱がループ搬送されるベルト機構。
  - **伸縮式給弾フィーダーアーム×2基**: 油圧ピストンを伸ばしてAT側へ展開し、先端給弾ノズルが往復ストローク。
  - **給弾LEDチェイス＆エアパージ蒸気**: `AmmoIcon` の3本バーが補給中に順送り点灯し、給弾サイクルで圧縮空気パージ蒸気パフ。
- **3D立体オーディオ**:
  - 進入ロック時: `ProceduralSfxFactory.create_hydraulic_clamp()`
  - 修理稼働中: `ProceduralSfxFactory.create_welding_arc()`
  - 弾薬補給稼働中: `ProceduralSfxFactory.create_mech_loader_loop()`

## 4. モジュールB: `SupplyRepairZone`（ベース大型複合整備ドック）
- **持ち分ファイル**:
  - `scripts/battlefield/SupplyZoneMechRig.gd`（新規 `class_name SupplyZoneMechRig extends Node3D`）
  - `scripts/battlefield/SupplyRepairZone.gd`
  - `scenes/battlefield/SupplyRepairZone.tscn`
  - `tests/test_supply_zone_mech_rig.gd`（新規）
  - ※`ProceduralSfxFactory.gd` には触らない（既存 `ProceduralSfxFactory.create_welding_arc()` とリグ内ローカルの軽量プロシージャル油圧/機械音を利用、または既存関数利用）。
- **メカ構造と演出**:
  - **既存契約の保持**: `PadMesh`, `CrossBarA/B`, `BeaconNE/NW/SE/SW`, `IndustrialDetails/RepairGantryPostW/E`, `RepairGantryBeam`, `WorkLampW/E`, `AmmoSupplyRack`, `HydraulicTank`, `ServiceLight` をすべて維持。
  - **重整備ターンテーブルリング＆ガイドLED**: 床外周にギア歯風インデックスタブ付きの大型回転リング＋発光マーキング。AT在圏時は回転速度と輝度が上がる。
  - **四隅回転パトライト付き油圧パイロン**: `BeaconNE/NW/SE/SW` の上部にガードケージ＋回転ビーコンヘッド＋昇降ロックガードを追加。AT在圏時に高速回転＆ロック展開。
  - **大型オーバーヘッド走行クレーン＆天井溶接アーム**: `RepairGantryBeam` の下に大型走行トロリーを配置し、アイドル時はゆっくり往復巡回、AT在圏時は対象ATのX座標へ自動追従。トロリー下から伸縮ホイストフックと天井用2関節IK溶接アームが稼働。
  - **東西大型サイド整備ロボットアーム×2基**: `RepairGantryPostW/E` に装着した2関節IKアーム。パッド内のAT（複数機時は各アームが別機体または別部位を担当）に対して溶接アプローチ＋火花・白煙・青白アークフリッカー光を発動。
  - **自動弾薬供給ユニット（`AmmoSupplyRack` 拡張）**: 弾薬ラックに連結する昇降リフト、回転式弾薬ドラム、往復シャトルローダー、給弾LEDインジケータ。AT在圏時に昇降＆シャトル往復。
  - **油圧・冷却プラント（`HydraulicTank` 拡張）**: 2連往復油圧ピストンコンプレッサー、回転式大型冷却ファン（アイドル低速→稼働高速）、高圧蒸気リリースベント（`CPUParticles3D` で周期噴出）。
  - **3D立体オーディオ**: 溶接アーム稼働時に既存の `ProceduralSfxFactory.create_welding_arc()` を使用（headless時無効、`_exit_tree`で必ず停止）。
