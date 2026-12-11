# #3255 缺陷版（红绿实测）补丁

> Rev 2（Round 1 Audit Bug 4 修复）：每条 Evidence Contract 行在同一 artifact 内
> 除绿色段外，还包含**缺陷版实测段**。缺陷版由 `scripts/verify-3255.sh` 在
> `tmp/wt-3255-neg-<n>`（detached worktree @ fix commit）应用下列补丁后真实运行，
> token 统一带 `NEG_` 前缀（R4 的 Rev 1 legacy 脚本段带 `NEG_LEGACY_`）。

| 补丁 | 缺陷形态 | 期望的缺陷 token（实测值） |
|---|---|---|
| `R1.patch` | 删除 `transferMerchantOwnership` 的 `merchantMemberIsAdmin` 前置校验 | `NEG_TRANSFER_TARGET_NOT_ADMIN_STATUS=200`、`NEG_TRANSFER_TARGET_NOT_ADMIN_IAM=1` |
| `R2.patch` | `guardSiteOwnerTarget` 恒 `true`（不再拦 OWNER 目标） | `NEG_SITE_UPDATE_OWNER_STATUS=200`、`NEG_SITE_UPDATE_OWNER_IAM_WRITES=1` |
| `R3.patch` | 回退 `GetBusinessRole` 的 `role == "OWNER"` 插入点与 `deriveByRelation` 的级别分支 | `NEG_OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=0`、`NEG_DERIVE_OWNER_SITE_SITE_ADMIN=0` |
| `R4`（无补丁文件） | 用 Rev 1 legacy 脚本（`organizations.type` 取级别、jsonb `::text` + 逗号分词、折叠式读取）；runner 用 `git log --reverse` 取首个引入脚本的提交并用 `git show` 取出 | `NEG_LEGACY_EMPTY_LEVEL_EXIT=2`（空中间列错位）、`NEG_LEGACY_JSONB_ADMIN_COMPLIANT=0`（jsonb 形态恒不匹配） |
| `R5.patch` | 删除 `docs/spec/api/api.md` 转让前置条件「必须已是 `merchant_admin`」 | `NEG_DOC_TRANSFER_TARGET_ADMIN=0` |
| `R6.patch` | 吞掉本地事务内 promote 错误（log-only 半同步） | `NEG_ROLLBACK_ADMIN_UID_UNCHANGED=0`、`NEG_PROMOTE_FAIL_STATUS=200` |

- `R4` 的缺陷版不落补丁文件（D-13）：runner 用 `git log --reverse` 取首个引入
  `scripts/owner-compliance-report.sh` 的提交，`git show` 取出 legacy 脚本后实测。
- 其余补丁由 `git diff HEAD` 生成（仅缺陷行改动），应用失败时 runner 直接 `exit 2`，不得伪造证据。
- 这些补丁只存在于证据 runner 内部，不进入生产代码路径。
