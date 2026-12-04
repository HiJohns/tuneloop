# Worktree dependency links (`scripts/worktree-post-create.sh`)

> Scope: this repository's local worktree preparation. The global
> `worktree-create.sh` is not modified; it only calls this repository's hook
> when `scripts/worktree-post-create.sh` exists.

## Why a new worktree has no `node_modules`

`worktree-create.sh` runs `git worktree add`, which checks out **tracked files
only**. `node_modules` is gitignored, so a fresh worktree can run neither
`npx vitest` (it tries to download the dependency tree) nor `npm run build`.
Copying or installing the tree per worktree is slow and duplicated; linking the
main tree's copy is enough for running tests and builds.

## Hook contract

`scripts/worktree-create.sh` invokes the hook right after `git worktree add`
and injects exactly two variables:

| variable | meaning |
|---|---|
| `OPENCODE_REPO_ROOT` | absolute path of the repository that owns the worktree (the "main tree") |
| `OPENCODE_WORKTREE_DIR` | absolute path of the freshly created worktree |

The hook is a plain file in this repository (never a symlink), so it travels
with the project and works on every node regardless of where the main tree and
the worktree root live. It only reads those two variables; no home directory,
user name or fixed layout is assumed.

**适用前提（限制）**：钩子只在 ignore 规则为「非目录型」的仓库上生效——目录型规则
（`node_modules/`）既不匹配「尚不存在的路径」也不匹配软链，见下一节。第三方仓库若用
目录型规则，需先按下一节处置，否则依赖链接会被 `WARN:DEPS_NOT_IGNORED` 跳过。

The hook always exits `0`. Preparation problems are reported as `WARN:` lines
so that worktree creation is never blocked.

## Dependency list format

`scripts/worktree-deps.txt` holds one repo-relative directory per line:

- blank lines and lines starting with `#` are ignored;
- every entry must be **gitignored** in this repository (otherwise the hook
  refuses to link it and prints `WARN:DEPS_NOT_IGNORED:<rel>`);
- the hook creates one link per entry for every `package.json` directory it
  finds in the worktree (dependency directories are pruned from the scan).

Adding another ecosystem (`vendor`, `.venv`, ...) is a one-line change to this
list; the hook itself is language agnostic.

## 目录型 vs 非目录型 ignore 规则（决定依赖链接能否建立）

钩子的唯一放行判据是 `git -C "<wt>" check-ignore -q "<rel>"` 成功，而 `gitignore`
规则有两种写法，只有一种能通过：

| 写法 | 例子 | 新建 worktree（路径尚不存在） | 建软链后 |
|---|---|---|---|
| **非目录型**（推荐） | `node_modules` | 匹配（`check-ignore` rc=0） | 匹配（软链不脏树） |
| 目录型 | `node_modules/` | **不匹配**（git 按「文件」判定不存在路径） | **不匹配**（目录型规则不套软链）→ 出现 `?? node_modules` 脏树 |

因此「PC 依赖曾经不建链」的根因就是 `.gitignore` 用了目录型写法：

- 症状：`frontend-mobile/node_modules` 链接成功，`frontend-pc/node_modules` 被
  `WARN:DEPS_NOT_IGNORED:frontend-pc/node_modules` 跳过（或反过来）。
- 判定：`git check-ignore -v frontend-pc/node_modules` 无输出 / rc≠0，或
  `.gitignore` 命中 `node_modules/$` 这类**末尾带斜杠**的规则。
- 处置：把规则末尾的 `/` 去掉（`node_modules/` → `node_modules`、
  `frontend-pc/node_modules/` → `frontend-pc/node_modules`），然后重跑钩子。
  本仓库已按此修正（`.gitignore` 两处），并在规则上方留了注释说明原因。

> 副作用：非目录型规则同样会忽略同名普通**文件**。本仓库跟踪的
> `node_modules` 路径为 0（`git ls-files | grep -cE '(^|/)node_modules/'` = 0），
> 所以没有影响；若某仓库跟踪了同名文件，需改用 `!` 例外规则。

## Output tokens

| token | meaning | what to do |
|---|---|---|
| `LINKED:DEPS:<rel>` | link created (or broken link rebuilt) | nothing |
| `SKIP:DEPS_EXISTS:<rel>` | the worktree already has a real directory | nothing, the existing directory wins |
| `HINT:MAIN_TREE_DEPS_MISSING:<rel>` | the main tree has no such directory | install dependencies in the **main tree** (`npm ci`) |
| `WARN:DEPS_NOT_IGNORED:<rel>` | the path is not gitignored | add an ignore rule; the hook never dirties a worktree |
| `WARN:DEPS_LINK_FAILED:<rel>` | `ln -s` failed (e.g. no symlink permission) | see the fallback below |
| `WARN:DEPS_LIST_MISSING` | `scripts/worktree-deps.txt` missing | restore the file; nothing was linked |
| `WARN:DEPS_BAD_ENTRY:<entry>` | list entry is absolute, contains `..` or whitespace | fix the entry; it is skipped |
| `WARN:POST_CREATE_ENV:<name>` | the injected variable is missing or not a directory | the hook exited without touching anything |

If `worktree-create.sh` prints `WARN:WORKTREE_POST_CREATE_FAILED`, the hook
itself crashed; the worktree still exists and can be prepared manually (below).

## Rule: 禁止在 worktree 内执行 `npm install`

A linked `node_modules` is **shared with the main tree**: `npm install` inside
the worktree writes through the link and mutates the dependency tree every node
uses. Do not do it.

- Install dependencies in the main tree instead (`npm ci` there), then recreate
  the worktree or rerun the hook.
- If a worktree really needs an isolated dependency tree, install it into a
  local copy (`npm ci --prefix <local dir>`) instead of writing through the link.

## 手工补跑 (existing worktrees, idempotent)

Worktrees created before this hook existed can be prepared by running it once.
The command only needs the two injected variables; it is safe to repeat:

```bash
OPENCODE_REPO_ROOT="<main tree>" OPENCODE_WORKTREE_DIR="<worktree>" \
  bash "<main tree>/scripts/worktree-post-create.sh"
```

The second run prints nothing for links that are already valid, rebuilds broken
links, and never overwrites a real directory.

## Platforms without symlink permission (Windows / Git Bash)

`ln -s` may fail (or require elevated privileges). The hook reports
`WARN:DEPS_LINK_FAILED:<rel>` and leaves the worktree untouched. In that case:

1. run builds/tests in the main tree, or
2. install an isolated dependency tree with `npm ci --prefix` inside the
   worktree, or
3. enable Windows Developer Mode / run the shell elevated so symlinks work.
