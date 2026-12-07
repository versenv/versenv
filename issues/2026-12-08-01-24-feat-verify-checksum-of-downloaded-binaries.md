# 配布物の checksum を検証し、侵害された上流の新しい版を自動で使わないようにする

- Priority: High
- Created: 2026-12-08 01:24 JST
- Completed:
- Model: Claude Opus 5.5
- Branch: feature/breaking-change-verify-checksum

## 目的

各 script が download した binary を、git に固定した checksum と照合してから実行するようにする。上流の配布元や署名鍵が侵害されても、侵害後に出た版や差し替えられた版を利用者が気付かずに実行する経路を塞ぐ。

## 経緯

- 2026-12-05 (UTC) 、 HashiCorp の GitHub の bot account 2 つ (`hc-github-team-secure-vault-core` と `hashibot-web`) が 12 個の repo に悪性の branch を push し、 CI の secret を外部に送信したと Aikido が報告した ( https://www.aikido.dev/blog/stolen-hashicorp-release-keys-users-at-risk )
  - 漏れたとみられる secret: `HC_RELEASES_KEY_PROD` / `HC_RELEASES_KEY_STAGING` 、 Signore (HashiCorp の署名 service) の認証情報、 Artifactory の token 、 Terraform Registry へ publish する token など
  - packer の repo も対象。 `hashicorp/terraform` (CLI 本体) は名前が挙がっていない
  - 漏れた release 用の資格情報が Terraform CLI と Packer の release にも使えるかは未確認 (推測)
  - 2026-12-07 時点で悪性の release は見つかっていない。 2026-12-08 時点で HashiCorp の公式発表 (security bulletin の 1 ページ目・ blog ・ status page) は見当たらない
- versenv の script は download した成果物を一切検証せず、 `<TOOL>_VERSION` が未設定・ `latest` ・ `stable` なら上流の最新版を自動で取る。盗まれた鍵で正規に署名された悪性版が出れば、版を固定していない利用者全員がそのまま実行する

## 優先度根拠

High 。署名鍵が漏れた可能性があり、 GPG 署名の検証では侵害後の悪性版を防げない。 versenv の既定の動き (未設定なら最新版) がそのまま被害経路になる。

## 現状・問題

- 23 本の script のいずれも checksum を検証しない
- 版の一覧・最新版の解決を上流にだけ頼っている
- download 済みの cache (`~/.cache/versenv/<tool>/<version>/bin`) は以後一切検証されない

## 完了条件

- [ ] 検証の流れ (cache 確認 → download → 照合 → 展開 → 検証済みの印) を `# versenv common` に実装し、 tool 固有の部分は URL と展開方法などの関数だけにする
- [ ] 23 本すべての `# versenv common` 以降が一致し、 `test.sh` がそれを機械的に検査する
- [ ] terraform と packer が、全 stable 版の `checksums/<tool>.tsv` と、その最新 100 版から生成した埋め込みの表を持つ
- [ ] terraform と packer の初期値を、 GPG 署名・ `Last-Modified` ・上流以外の記録で照合した結果をこの issue に記録する
- [ ] 表に無い版は `<TOOL>_CHECKSUM` の指定が無ければエラーになる
- [ ] `<TOOL>_VERSION` が未設定・ `latest` ・ `stable` のとき、表の中で cooldown を過ぎた最新の版を使う
- [ ] `VERSENV_COOLDOWN_DAYS` (既定 7) が、明示した版にも効く
- [ ] `versenv stables` は表から、 `versenv versions` は上流から一覧する
- [ ] 検証済みの印が無い cache は 1 回だけ取り直して照合する
- [ ] 改ざんした成果物の拒否・表に無い版・ cooldown ・印の無い cache を、 local の fixture で検査する test がある (`/bin/bash` 3.2 でも通る)
- [ ] 週 1 回の定期実行の CI が、公開から 7 日経った版を表に加える PR を作る (自動 merge しない)
- [ ] 残り 21 本も表を持つ
- [ ] README と SPEC.md を更新する

## 解決方法

設計の決定事項は SPEC.md に記す。 PR は次のとおり分ける。

1. PR 1: 共通部分の検証の流れ、 terraform と packer の表、表を更新する CI 、 test 、 SPEC.md と README
2. PR 2 以降: 残り 21 本を checksum の形式ごとにまとめる

## 設計方針

SPEC.md を参照。

## 調査ログ

- 2026-12-08 00:55: Terraform の最新は 1.17.3 (GitHub release 2026-12-02T13:43:10Z) 。 2026-12-05 以降の新しい版は無い
- 2026-12-08 01:10: 残り 21 本の上流を調査
  - checksum を公開していない: arcgen ・ aws ・ ddlctl ・ direnv ・ typos
  - SHA-1 だけ: ghq (`SHASUMS`)
  - 成果物ごとの checksum file: kubectl ・ helm ・ sccache
  - それ以外は `<hash>  <file>` 形式の sha256 の checksum file を公開している
- 2026-12-08 01:20: HashiCorp の公開鍵 (`https://www.hashicorp.com/.well-known/pgp-key.txt`) は Wayback Machine に 2026-09-10 の snapshot がある。侵害前の記録として鍵の照合に使える
- 2026-12-08 01:20: 管理者の手元の cache に、 2026-12-05 より前に download した terraform の darwin_arm64 の zip が 1.7.0 〜 1.17.1 の範囲で残っている。上流以外の記録として初期値の照合に使える
