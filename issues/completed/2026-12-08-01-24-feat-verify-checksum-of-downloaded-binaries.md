# 配布物の checksum を検証し、侵害された上流の新しい版を自動で使わないようにする

- Priority: High
- Created: 2026-12-08 01:24 JST
- Completed: 2026-12-09 04:43 JST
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

- [x] 検証の流れ (cache 確認 → download → 照合 → 展開 → 検証済みの印) を `# versenv common` に実装し、 tool 固有の部分は URL と展開方法などの関数だけにする
- [x] 23 本すべての `# versenv common` 以降が一致し、 `test.sh` がそれを機械的に検査する
- [x] terraform と packer が、全 stable 版の `checksums/<tool>.tsv` と、その最新 100 版から生成した埋め込みの表を持つ
- [x] terraform と packer の初期値を、 GPG 署名・ `Last-Modified` ・上流以外の記録で照合した結果をこの issue に記録する
- [x] 表に無い版は `<TOOL>_CHECKSUM` の指定が無ければエラーになる
- [x] `<TOOL>_VERSION` が未設定・ `latest` ・ `stable` のとき、表の中で cooldown を過ぎた最新の版を使う
- [x] `VERSENV_COOLDOWN_DAYS` (既定 7) が、明示した版にも効く
- [x] `versenv stables` は表から、 `versenv versions` は上流から一覧する
- [x] 検証済みの印が無い cache は 1 回だけ取り直して照合する
- [x] 改ざんした成果物の拒否・表に無い版・ cooldown ・印の無い cache を、 local の fixture で検査する test がある (`/bin/bash` 3.2 でも通る)
- [x] 週 1 回の定期実行の CI が、公開から 7 日経った版を表に加える PR を作る (自動 merge しない) — `.github/workflows/update-checksums.yml` (PR #60) 。 main での手動実行 https://github.com/versenv/versenv/actions/runs/48141177867 が PR #65 を作った。定期実行も同じ job を動かす
- [x] 残り 21 本も表を持つ
- [x] README と SPEC.md を更新する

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
  - ~~それ以外は `<hash>  <file>` 形式の sha256 の checksum file を公開している~~ (03:20 訂正: protoc も protoc の zip の checksum file を公開していない。 v33.0 の release にあるのは zip と in-toto の attestation (`.jsonl`) だけで、 attestation が protoc の zip を対象に含むかは未調査。 protoc 以外は sha256 の checksum file を公開している)
- 2026-12-08 01:20: HashiCorp の公開鍵 (`https://www.hashicorp.com/.well-known/pgp-key.txt`) は Wayback Machine に 2026-09-10 の snapshot がある。侵害前の記録として鍵の照合に使える
- 2026-12-08 01:20: 管理者の手元の cache に、 2026-12-05 より前に download した terraform の darwin_arm64 の zip が 1.7.0 〜 1.17.1 の範囲で残っている。上流以外の記録として初期値の照合に使える
- 2026-12-08 01:35: terraform と packer の初期値の照合結果
  - `Last-Modified`: terraform の stable 290 版と packer の stable 137 版について、 `SHA256SUMS` ・ `.72D7468F.sig` ・ `.sig` ・ 4 platform の zip を HEAD で確認した。 2026-12-05 以降の値は 0 件。最新は terraform 1.17.3 の `SHA256SUMS` (2026-12-02 13:43:33 GMT) と packer 1.16.3 の `SHA256SUMS` (2026-11-25)。古い版の `SHA256SUMS` は 2022-05-09 に再 upload されている (再署名に伴うものとみられる)
  - 公開鍵: Wayback Machine の 2026-09-10 の snapshot (`https://web.archive.org/web/20260910075836id_/https://www.hashicorp.com/.well-known/pgp-key.txt` 、 gzip で返る) を展開した内容は、現在の鍵 file と byte 単位で一致した。 fingerprint は `C874011F0AB405110D02105534365D9472D7468F`
  - GPG 署名: 427 件 (terraform 290 ・ packer 137) の `SHA256SUMS` すべてが上記の鍵の subkey `374EC75B485913604A831CC7C820C6D5CD27AB87` で正しく署名されていた。署名日時が 2026-12-05 以降のものは 0 件 (最新は terraform 1.17.3 の 2026-12-02) 。ただし署名日時は署名鍵の持ち主が自由に決められ、漏れた鍵なら遡った日時でも署名できるため、侵害前の証拠にはならない (補強に留まる)
  - 管理者の手元の cache: 2026-12-05 より前に download した terraform の darwin_arm64 の zip 28 個 (1.7.0 ・ 1.10.5 〜 1.17.1 の一部) の sha256 が、すべて上流の `SHA256SUMS` の行と一致した
  - `hashicorp/homebrew-tap`: 2026-12-05 より前の commit の `Formula/packer.rb` (packer 1.8.6 〜 1.16.3 の 30 版) と `Formula/terraform.rb` (terraform 1.16.5 〜 1.17.3 の 6 版) の sha256 が、すべて上流の `SHA256SUMS` と一致した。 packer 1.8.6 だけは bump の commit の darwin の 2 件が不一致だったが、 2023-03-20 の commit `Update SHASUMS (#218)` 以後は一致する (darwin の成果物を 2023 年に差し替えた記録とみられる) 。ただし同じ HashiCorp の org の bot が更新する repo で、 commit の日時も commit した者が決められるため、上流以外の記録には当たらない (補強に留まる)
- 2026-12-08 01:44: 上流以外の記録を追加で照合した
  - `ScoopInstaller/Main` (HashiCorp と無関係の org が管理する Windows 向けの package manager) の `bucket/packer.json` と `bucket/terraform.json` の、 2026-12-05 より前の commit に記録された Windows の zip の sha256 が、すべて上流の `SHA256SUMS` の行と一致した。範囲は packer 1.7.8 〜 1.16.3 の 40 版と terraform 1.16.1 〜 1.17.3 の 10 版
  - 侵害前の証拠として扱えるのは、 S3 が付ける `Last-Modified` (upload した者が変えられない) と、 HashiCorp 以外の者が侵害前に記録した値 (管理者の手元の cache と Scoop) だけである
  - 結論: 現在の上流の `SHA256SUMS` を初期値に採用する。ただし初期値も CI と同じく公開から 7 日経った版だけを入れるため、 terraform 1.17.3 (`Last-Modified` 2026-12-02 13:43:33 GMT 、照合時点で約 5.1 日) は今回の表に入れない。 `TERRAFORM_VERSION` が未設定のときに使う版は当面 1.17.2 になる
- 2026-12-08 02:21: PR 1 の実装を終えた
  - `checksums/update.sh` で表を作った。 terraform 289 版と packer 137 版 (stable 版のうち公開から 7 日経ったもの) 。 terraform 1.17.3 は公開から 7 日未満のため入っていない。全 426 行の sha256 が、 01:35 に照合した `SHA256SUMS` と一致した
  - 署名の検証は `gpgv` で行う。 `gpg --import` は gpg-agent に接続できない環境で exit 2 になり、 `gpgv` は trust database も gpg-agent も要らないため
  - `$(...)` の中では `set -e` が効かないため、 `VERSENV_COOLDOWN_DAYS` が不正なとき cooldown 0 として最新版を解決する経路があった。各 status を明示的に検査するよう直し、 test を加えた
  - 実装を壊した複製 9 種 (照合が常に成功する・ cooldown を検査しない・印を検査しない・失敗時に cache を消さない など) で、 `tests/verify_test.sh` がすべて失敗することを確かめた
  - 実際の network で、 `TERRAFORM_VERSION` が未設定なら 1.17.2 を使うこと、 1.17.3 (表に無い) と 1.0.0 (表の 100 版より古い) を拒否すること、誤った `TERRAFORM_CHECKSUM` を拒否することを確かめた
  - `.github/workflows/update-checksums.yml` は default branch に入るまで実行できないため、まだ動かしていない
- 2026-12-08 03:20: PR 2 ( https://github.com/versenv/versenv/pull/56 ) を draft で作成した。対象は sha256 の checksum file を公開している 11 本 (buf ・ eksctl ・ fzf ・ gitleaks ・ golangci-lint ・ goreleaser ・ hammer ・ migrate ・ sops ・ stern ・ tflint)
  - `checksums/update.sh` は `bin/<tool>` を subshell で source し、 `uname` を差し替えて 4 platform の URL を得る。 URL の組み立てを `bin/<tool>` と `checksums/update.sh` で二重に持たないため
  - 上流に成果物が無い版 (release の無い tag や、 `bin/<tool>` が指す file の無い release) は飛ばす。記録済みのどの版より新しい版で起きた場合は、上流が file 名を変えた疑いがあるため、他の版と tool を記録してから exit 3 で終わる。 workflow は PR を開いてから失敗する
  - 毎週の再照合の対象が 13 本に増えるため、 workflow の timeout を 60 分から 120 分にした
  - 上流の癖:
    - fzf: 0.54.0 より前の tag に `v` が無い。 0.54.2 より前の darwin 向けは zip
    - goreleaser: 旧 script は `goreleaser_Linux_aarch64` を探していたが、その名前の成果物は無い (`arm64` が正しい)
    - sops: 3.8.0 より前は checksum file が無い。表に入らず、 checksum file 型の検証は checksum file を前提とするため `SOPS_CHECKSUM` を指定しても実行できない
  - 表の最古の版が以後の記録の下限になる。 `checksums/update.sh` は最古の版より新しい版だけを候補にするため、 `bin/<tool>` を直して古い版に対応させた場合は tsv を消して作り直す
  - Apple silicon 向けの build が無い古い版 (fzf 0.24.0 ・ gitleaks 8.0.3 など) は、 darwin arm64 では "does not list" のエラーになる。旧 script でも失敗していた
- 2026-12-08 03:20: 残りの tool の方針
  - checksum を公開していない 7 本 (arcgen ・ aws ・ ddlctl ・ direnv ・ ghq ・ protoc ・ typos) は、公開から 7 日経った時点で download した成果物の sha256 を記録する。上流が保証する値ではないことを SPEC.md に明記した。 ghq の `SHASUMS` は SHA-1 のため使わない
  - 上の型は初回に最新 100 版だけを記録し、記録済みの行を毎週は再照合しない。再照合すると毎週すべての成果物を download することになるため
  - aws (aws-cli) は GitHub の source archive の sha256 を固定し、それを build する
  - 最後の PR で、表を持たない script 向けの旧経路を `# versenv common` から消す
- 2026-12-08 04:00: 成果物ごとに checksum file を置く 3 本 (helm ・ kubectl ・ sccache) の調査
  - helm: `.sha256sum` は 3.0.0 ・ 3.5.0 ・ 3.5.1 などに無いが、 `.sha256` は 2.0.0 ・ 3.0.0 ・ 3.18.0 ・ 4.3.3 のいずれにもある。 `.sha256` を使う (01:10 の時点では `.sha256sum` を想定していた)
  - kubectl: ~~`.sha256` は 1.16.0 から。それより前の版は binary があっても表に入らない~~ (04:05 訂正: 1.13.11 ・ 1.14.7 ・ 1.15.4 以降の patch 版にもあった。 1.15.0 と 1.16.0 だけを調べて境界を推測していた。表は 1.13.11 から 1.37.3 までの 350 行で、 `.sha256` の無い版は binary があっても表に入らない)
  - sccache: 0.2.15 より前の版は、 `bin/sccache` が指す名前の成果物が無く表に入らない
  - この型の行は platform ごとの sha256 を並べる。 Apple silicon 向けの build が無い版 (helm 3.4.0 など) は、 darwin arm64 では download が 404 で失敗する (旧 script と同じ)
  - 表の作成にかかった時間: sccache 456 秒、 helm 1195 秒、 kubectl 2383 秒。版ごとに 4 platform の checksum file を取得するため、毎週の再照合もこの型が長い
- 2026-12-08 04:45: checksum を公開していない 7 本 (arcgen ・ aws ・ ddlctl ・ direnv ・ ghq ・ protoc ・ typos) を、成果物そのものの sha256 を固定する型にした
  - 表: arcgen 6 行 (0.0.6 〜 0.0.11) 、 ddlctl 9 行 (0.0.3 〜 0.0.17) 、 direnv 59 行 (2.4.0 〜 2.38.2) 、 ghq 72 行 (0.7.1 〜 1.12.0) 、 protoc 79 行 (21.0 〜 36.2) 、 typos 94 行 (1.25.0 〜 1.52.2) 、 aws 96 行 (2.36.0 〜 2.42.7)
  - typos: crate-ci/typos には `typos-dict-v*` ・ `varcon-core-v*` ・ `dictgen-v*` など、同じ repo の別の crate の tag もある。旧 script の版一覧はこれらも typos の版として拾っていたため、 `refs/tags/v` で始まる tag だけを見るよう直した。最初に作った表は誤った一覧の最新 100 版から作られ、最古が 1.31.2 だった。表の最古の版は以後の記録の下限になるため、 tsv を消して作り直した
  - protoc: protobuf の repo には、 protoc の zip が無い 5.x ・ 6.x の tag (言語 runtime の版) もある。最新 100 版の枠の一部をこれらが占めるため、表は 21.0 からになった
  - direnv: 2.38.0 は tag だけで release が無く、表に入らない
  - Apple silicon 向けの build が無い版 (direnv 2.25.0 より前、 ghq 1.2.1 より前) の行は、上流にある platform の sha256 だけを持つ。 darwin arm64 では download が 404 で失敗する (旧 script と同じ)
  - aws (aws-cli):
    - 旧 script と同じく、 tag の source archive を `./configure --with-download-deps` ・ `make` ・ `make install` で build する。表は archive の sha256 を固定する。 build は archive 内の `requirements/download-deps/*-lock.txt` を `pip install -r` で入れ、 lock file の各 package は `--hash=sha256:...` を持つため、 pip は hash の検査 mode で依存を検証する
    - archive を zip から tar.gz に変えた。 Homebrew の `Formula/a/awscli.rb` も同じ tar.gz の URL を sha256 で固定しており、 GitHub が tar.gz の生成方法を変えれば広く壊れるため、 zip より変わりにくいと判断した (推測) 。同じ tag の tar.gz を 2 回取得し、 sha256 が一致することは確かめた
    - Homebrew の `Formula/a/awscli.rb` の直近 60 commit に記録された 2.39.1 〜 2.42.7 の 23 版の sha256 が、表とすべて一致した。 Homebrew が記録した時点から今日まで、 archive が変わっていないことの裏付けになる
    - codeload.github.com の応答には `Last-Modified` が無い。公開日時には、 AWS が同じ版で公開する `https://awscli.amazonaws.com/awscli-exe-linux-x86_64-<version>.zip` の `Last-Modified` を使う (`checksums/update.sh` の `ScriptPublishedURL`)
    - `configure` は 2.10.0 からある。それより前の版は build できない (表の 96 版はすべて 2.36.0 以降)
    - 実際に build して実行した: macOS arm64 (Python 3.15) で表の既定の版 2.42.7 を 41 秒、 Linux aarch64 (`debian:latest` 、 Python 3.13) で 2.43.0 を 70 秒
    - GitHub が source archive の生成方法を変えると全行が不一致になる。この型は記録済みの行を毎週は再照合しないため、気付くのは利用者の失敗による
  - GitHub の release の asset には、 GitHub が upload 時に計算した sha256 (`digest`) が付く。ただし 2025-06 ごろより後に upload された asset だけで、 release 単位で arcgen 0/24 ・ ddlctl 3/25 ・ direnv 4/66 ・ ghq 10/85 ・ protoc 32/224 ・ typos 62/307 にしかない。 GitHub が upload された file から計算する値で、 file が差し替えられれば値も変わるため、信頼の根拠は download した値と変わらない。使えば download を省けるが、今回は使わない (使うかは未決。使うなら別 PR)
  - 表の作成にかかった時間: aws 約 710 秒 (版ごとに約 20 MB の archive を download する) 、 typos 約 1583 秒
  - PR: https://github.com/versenv/versenv/pull/58 (https://github.com/versenv/versenv/pull/57 の上に積む)
  - 既知の制限: aws の公開日時は installer から取り、 archive の元になる tag からは取らない。 AWS が installer を公開した後に aws-cli の tag が付け替えられると、 `checksums/update.sh` は付け替えから 7 日を待たずに新しい archive を記録する。記録済みの行は影響を受けない (付け替え後の archive は照合で失敗する) 。 PR の Remark に書いた
- 2026-12-08 04:58: 週次の workflow と同じ処理を手元で全 tool に対して実行し、 3139 秒 (約 52 分) で終わった。 workflow の timeout (120 分) に収まる
- 2026-12-08 05:00: 利用側の自動化との相互作用 (利用側の repo で terraform の script を差し替えた時に確かめた)
  - 利用側に、 `terraform versenv stables | tail -n 1` を最新版とみなして `TERRAFORM_VERSION` を書き換える定期 job がある場合、表に無い新しい版を `TERRAFORM_CHECKSUM` で例外的に使っている間は、表の最新版への downgrade を提案する (実測: 1.17.3 を使っている状態で 1.17.2 を返した)
  - 表は script に埋め込まれるため、 script を更新しない限り、その job は表の最新版より先へ上げない
  - その job で `versenv self-update` した script を実行すると、 versenv の main が侵害された時に、その script が利用側の CI の secret (PR を作る token など) を持って動く。 bot が作る PR の CI (terraform plan など) でも、 review の前に実行される。 self-update は、人が実行して review する PR で行うのが安全
  - README に利用側への注意として書くかは未決
- 2026-12-08 05:15: 最後の PR で、表を持たない script 向けの旧経路を `# versenv common` から消した ( https://github.com/versenv/versenv/pull/59 、 https://github.com/versenv/versenv/pull/58 の上に積む)
  - `VersenvHasChecksumTable` と、 `GetProgramLatestStableVersion` ・ `SubcommandGetProgramStableVersions` ・ `ExecProgram` へ分岐していた箇所を削除した。表を失った script が、検証なしで download して動く経路が残らない
  - `tests/common_section_test.sh` は、すべての script に表・ hook の関数・ tsv があることを検査する。 `bin/ghq` の表を消した複製で FAIL することを確かめた
  - 残る完了条件は週次の CI だけ。 main で定期実行 (月曜 00:00 UTC) か手動実行が PR を作った時点で check し、この issue を `issues/completed/` へ移す
- 2026-12-08 05:50: 週次の workflow が PR を作れないことが分かり、 GitHub App の token で PR を作るようにした
  - workflow は `github.token` で `gh pr create` するが、 repo の設定「Allow GitHub Actions to create and approve pull requests」が OFF (`actions/permissions/workflow` の `can_approve_pull_request_reviews: false`) で、 repo 側の画面では ON にできなかった。 org 側の設定で止まっている可能性が高いが、 org の設定は読む権限が無く未確認
  - 案: (A) org と repo の設定を ON にする、 (B) versenv だけに install した GitHub App の token で PR を作る、 (C) workflow は branch の push までにして PR は人が作る。 B を採った
    - A は org の全 repo の workflow に PR の作成と承認を開き、さらに `GITHUB_TOKEN` が作った PR では他の workflow が動かない。週次の PR は `bin/` の表を書き換えるため、表と tsv の照合などの check が自動で走らない形は避けた
    - C は毎週の人手と、 branch ができたことに気付く仕組みが要る
    - B の負担は App の private key を secret として管理すること
  - App は Contents と Pull requests の write だけを持ち、 versenv にだけ install した。 client ID と private key は environment `update-checksums` の secret (`UPDATE_CHECKSUMS_APP_CLIENT_ID` ・ `UPDATE_CHECKSUMS_APP_PRIVATE_KEY`) で、 environment は `main` からだけ使える
  - job を 2 つに分けた。上流の file を download し test する job は secret を持たず、変更を patch として artifact で渡す。鍵を使う job は patch を当て、 `checksums/` と `bin/` の外を変える patch を拒み、前の job が作った物を実行しない。同じ job の中では、後の step で使う secret も job の開始時から runner に渡り、 runner では sudo も使えるため、 step の順序 (token を download の後に作る) だけでは鍵を守れない。最初の版は step の順序で分けており、 review で誤りと分かって直した
  - `github.token` は両方の job で `contents: read` にし、 `actions/checkout` は credential を残さない
  - App が作る PR では他の workflow が動くため、 `auto-assign` が bot を assignee にしようとして失敗する。 PR の作者が bot なら `auto-assign` を飛ばすようにした。 `label-checker` は title の `chore(checksums):` から `chore` を付ける。 `task-list-checker` は、 PR 本文の「Each version is a genuine release」に maintainer が check を付けるまで失敗し、 merge 前の確認を強制する
  - PR: https://github.com/versenv/versenv/pull/60
  - environment が `main` に限るため、 branch 上で workflow を試せない。動作の確認は main に入れた後の手動実行で行う。表は今日作ったばかりで、今実行しても新しい版が無く、 App の token を作る job まで進まない見込み (未実測) 。 terraform 1.17.3 が 7 日の cooldown を越える 2026-12-09 22:43 JST 以降の手動実行か、 2026-12-14 の定期実行で確かめる
- 2026-12-08 11:19: PR #64 で `update-checksums.yml` の `actions/checkout` を v6.1.0 から v7.0.1 にした (SHA で参照)。上の初回の実行は v7.0.1 で動く
- 2026-12-09 04:43: maintainer が main で `update-checksums` を手動実行し (https://github.com/versenv/versenv/actions/runs/48141177867) 、成功した。 GitHub App が PR #65 を作った
  - job `update` は 17 分 11 秒、 `open-pull-request` は 14 秒。手元で測った 52 分より短い。 `actions/checkout` v7.0.1 (PR #64) で動いた
  - 記録した版: aws 2.43.0 ・ 2.43.1 、 typos 1.53.0 。 terraform 1.17.3 は cooldown が 2026-12-09 22:43 JST に明けるので、まだ入らない
  - PR #65 では他の workflow も動いた。 `label-checker` が `chore` を付け、 CODEOWNERS で review が依頼された。 `auto-assign` は作者が bot なので飛ばされた。 `task-list-checker` は maintainer が check を付けるまで失敗する
  - PR #65 の中身を手元で別に照合した。 typos 1.53.0 の 4 つの sha256 は GitHub が release asset に付ける digest と一致した (release は immutable) 。 aws 2.43.0 ・ 2.43.1 の source archive は手元で download した sha256 と一致した。 published の epoch は PR 本文の時刻と一致した
- 2026-12-09 04:43: maintainer の判断で、定期実行は週 1 回のままにする
  - 毎日にすると、版を使えるまでが公開から 7〜14 日ではなく 7〜8 日になる
  - 週 1 回にする理由: merge は maintainer の review を通すので、使えるまでの速さは実行の頻度より review の頻度で決まる。 workflow は実行のたびに PR を force push して本文を上書きするので、毎日では review の check が毎日外れる。記録済みの版の再照合のための download も 7 倍になる
  - 急ぐ版は手動実行するか、利用者が `<TOOL>_CHECKSUM` で使う
- 2026-12-09 04:48: maintainer が PR #65 の check list (各版が本物の release であること) を確認して approve し、 merge した
