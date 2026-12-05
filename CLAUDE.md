# 工作流硬性约定（所有会话必须遵守）

本文件由 Claude Code 自动加载，适用于本仓库的所有会话。构建与交付流程沿用
StockTerminal 的约定；项目本身的构建细节见 `.cursor/rules/project.mdc` 和 README。

## 改完代码的固定流程

1. **本地迭代**：`./scripts/verify.sh`（默认 fast）= 全量测试 + debug 构建安装，
   装到 `/Applications/大模型额度.app` 并启动。测试用仓库自带执行器，全部跑完不到
   1 秒，没有 affected 模式；只改文档时跳过测试。
2. **提交**：commit 前先与用户确认改动范围与提交信息；按路径显式 `git add`，
   不要 `git add -A` 把其他会话的未提交改动带进来。功能改动走短分支
   （`feat/…` / `fix/…`），文档类改动可直接在主分支提交。
3. **产出可运行的应用**：交付必须包含构建安装（`verify.sh` 已包含），并把安装路径
   告诉用户；没有构建产物不算交付。
4. **release 产物**：`./scripts/verify.sh full`（全量测试 + Release 构建安装）；
   只验证编译用 `NO_SIGN=1 ./scripts/build.sh`，不做签名也不用于手测。
5. **不要用 `swift test`**：测试执行器在 `Tests/QuotaCoreTests/TestSupport.swift`，
   统一走 `./scripts/test.sh`；`swift build` 只用来确认 `Package.swift` 能编译。

## 构建约束

- 构建目录必须在仓库外（默认 `~/Library/Caches/ModelQuotaBar/xcode`）：仓库在
  iCloud 同步的桌面，FileProvider 扩展属性会让 codesign 失败。
- 小组件扩展必须由 Apple 签发的证书签名才会被系统加载；工程里两个 target 已配
  Team，换机器时用 `TEAM_ID=…` 覆盖。签名失败多半是钥匙串上锁（屏幕锁定）。
- 每次构建自动生成新的 `CURRENT_PROJECT_VERSION`，否则 WidgetKit 会一直复用旧扩展。
- 装完如果小组件仍显示灰色占位骨架：把小组件移除后重新添加（`install.sh` 已刷新
  LaunchServices 注册记录）。

## 其他

- 同一检出目录可能同时有多个会话在工作：编辑、构建前留意 `git status` 与进程，
  避免互相覆盖。
- 凭据只存本机共享容器（`credentials.json`，0600），不要上传、不要打印 AK/SK；
  调试输出里也不要出现凭据原文。
