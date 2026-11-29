# Iron Mud Front

スタイリッシュではない、実弾が飛び交う泥臭い戦場をテーマにした **5vs5 PvE 3D TPS AT（Armored Trooper / 装甲機動兵器）アクション**（Godot 4.7）。

- **二足ローラーAT**（歩かずローラーで滑走・慣性ドリフト・ターンピック金属杭による強制急旋回・逆関節バリエーション）と **四脚戦車AT**（重火力移動砲台）
- **プラント制圧＋コア破壊型** の5vs5チーム戦
- **3部位破損（胴体・脚部・腕/砲塔）** と支援ATによる前線修理・スモーク連携

## ドキュメント
- 設計仕様書: [docs/DESIGN_SPEC.md](docs/DESIGN_SPEC.md)
- 世界観・AT定義・企業設定: [docs/CORPORATE_LORE.md](docs/CORPORATE_LORE.md)
- 開発WBS: [docs/WBS.md](docs/WBS.md)
- 作業者向けガイド: [AGENTS.md](AGENTS.md)

## ディレクトリ構成
- `docs/` — 設計仕様書・世界観/企業設定・WBS・テスト記録
- `scenes/` — メインシーン・マップ・AT・UI・エフェクトの `.tscn`
- `scripts/` — GDScript（`core/`, `mech/`, `weapons/`, `ai/`, `battlefield/`, `ui/`）
- `data/` — AT・兵科・武器などの `.tres` リソースデータ
- `assets/` — 3Dモデル・テクスチャ・企業ロゴ・マテリアル・音声
- `tools/` — テクスチャ・アセット生成スクリプト
- `tests/` — ヘッドレス自動テスト (`test_*.gd`)

## 開発環境
- Godot 4.7（Forward Plus / Jolt Physics / GDScript）
