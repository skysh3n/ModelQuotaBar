# 大模型额度 · ModelQuotaBar

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)](#安装)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

macOS 桌面小组件与应用：一眼看到大模型套餐还剩多少。支持通义千问 Token Plan、DeepSeek、火山引擎方舟、Cursor 和 Qoder CN 的剩余额度与账户余额，数据只保存在本机。

支持的来源：

| 来源 | 看什么 |
|------|--------|
| **通义千问** Token Plan（个人版） | 5 小时 / 每周 / 每月剩余，用量包 Credits |
| **DeepSeek** | 账户余额 |
| **火山引擎** | 方舟 Coding Plan 的 5 小时 / 每周 / 每月额度 + 节省计划剩余 / 总额 + 账户可用余额 |
| **Cursor** | 每周剩余 + Credits |
| **Qoder CN** | 每月 Credits + 附加/专属资源包 |

主应用里配置账号；桌面上放小组件。主应用关掉后，小组件也会自己更新。界面是中文。

## 界面预览

<p align="center">
  <img src="docs/images/app-card.png" width="420" alt="主应用额度概览">
</p>

### 各来源的小组件

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="docs/images/widget-qwen.png" width="168" alt="通义千问 Token Plan 桌面小组件"><br><sub>通义千问 Token Plan</sub></td>
      <td align="center"><img src="docs/images/widget-deepseek.png" width="168" alt="DeepSeek 账户余额桌面小组件"><br><sub>DeepSeek</sub></td>
      <td align="center"><img src="docs/images/widget-volcengine.png" width="168" alt="火山引擎方舟用量桌面小组件"><br><sub>火山引擎</sub></td>
    </tr>
  </table>
  <table>
    <tr>
      <td align="center"><img src="docs/images/widget-cursor.png" width="168" alt="Cursor 订阅用量桌面小组件"><br><sub>Cursor</sub></td>
      <td align="center"><img src="docs/images/widget-qoder.png" width="168" alt="Qoder CN 订阅用量桌面小组件"><br><sub>Qoder CN</sub></td>
    </tr>
  </table>
</div>

### 双来源组合

<p align="center">
  <img src="docs/images/widget-dual-qoder-cursor.png" width="344" alt="Qoder CN 与 Cursor 双来源桌面小组件">
  <img src="docs/images/widget-dual-qwen-deepseek.png" width="344" alt="通义千问与 DeepSeek 双来源桌面小组件">
</p>

<p align="center">
  <img src="docs/images/widget-dual-volcengine-cursor.png" width="344" alt="火山引擎与 Cursor 双来源桌面小组件">
</p>

## 使用前须知

- 需要 **macOS 14** 或更高。
- 目前只提供**源码**，要自己在电脑上构建一次（约 5～10 分钟）。
- 需要安装 **Xcode**，并用**免费 Apple ID** 登录一次（系统要求：桌面小组件必须签名，否则不会出现在小组件库里）。
- 没有「下载 dmg 双击即用」的安装包（那需要付费苹果开发者账号做公证）。

## 安装

### 1. 下载并打开工程

```bash
git clone https://github.com/skysh3n/ModelQuotaBar.git
cd ModelQuotaBar
open ModelQuotaBar.xcodeproj
```

### 2. 在 Xcode 里登录并选签名

1. `Xcode → Settings… → Accounts` → 用你的 Apple ID 登录（免费即可）。
2. 左侧点工程 → **TARGETS** 里的 `ModelQuotaBar` → **Signing & Capabilities** → **Team** 选你的账号。
3. 对 **`QuotaWidget`** 做同样操作。
4. 菜单 **Product → Run**（或按 ⌘R）运行一次。

### 3. 以后一键安装到「应用程序」（可选）

先在 Xcode 里配好 Team，再在终端执行：

```bash
./scripts/install.sh
```

会构建并安装到 `/Applications/大模型额度.app`。若提示要 Team ID：

```bash
TEAM_ID=你的TeamID ./scripts/install.sh
```

> Team ID 在 [Apple 开发者账户页](https://developer.apple.com/account) 或 Xcode 账号详情里能看到（一串字母数字）。

## 怎么用

### 在应用里添加账号

打开 **大模型额度**，在下方「额度来源」里打开你要用的服务：

1. 点 **「登录获取」**（推荐），在弹出窗口里登录即可。  
2. DeepSeek 没有网页登录：到 [platform.deepseek.com](https://platform.deepseek.com/) 复制 API 密钥，粘贴后点「测试连接」。

| 来源 | 推荐方式 | 注意 |
|------|----------|------|
| 通义千问 | 登录获取 | 选对「中国站 / 国际站」 |
| DeepSeek | 粘贴 API Key | — |
| 火山引擎 | 粘贴 Access Key ID + Secret Access Key | 建议用子账号，授予 `BillingCenterReadOnlyAccess`（费用中心只读，含账单）与 `ArkReadOnlyAccess`（方舟只读） |
| Cursor | 登录获取 | 尽量用邮箱或 GitHub；Google 登录在内嵌窗口里常被拦 |
| Qoder CN | 登录获取 | 用阿里云账号 |

提示「登录会话已失效」时，再点一次「登录获取」就行。

### 把小组件放到桌面

1. 桌面空白处 **右键 → 编辑小组件**。
2. 搜索 **「大模型额度」**，拖到桌面。
3. **右键小组件 → 编辑**，打开你想看的来源开关。

说明：

- **小尺寸**只显示 1 个来源；**中尺寸**并排最多 **2** 个。
- 不同来源按内容用不同版式：余额型显示大号金额，节省计划显示剩余 / 总额和进度条，百分比型显示百分比和进度条。
- 卡片上会显示数据的更新时间，方便确认是否是刚刷新的数字。
- 要先在主应用里启用并登录成功，小组件里才会真正显示。
- 右上角 **刷新按钮** 可马上更新；平时系统大约十几分钟自动刷新一次。
- 打开主应用时，额度也会每 1 分钟自动刷新一次；切回应用时若数据已过期会自动补一轮，也可以随时点「刷新」。

### 常见问题

**小组件库里找不到？**  
多半是没签名成功。回到 Xcode 给两个 TARGET 都选好 Team，再 Run 或执行 `./scripts/install.sh`。

**小组件是灰色的？**  
删掉桌面上的小组件，再重新添加一次。用 `install.sh` 安装一般更稳。

**数字不更新？**  
点小组件右上角刷新；或打开主应用点「刷新」。主应用开着时会自动刷新，切回应用时过期的数据也会自动补一轮。若提示会话失效，重新「登录获取」。

**显示的是「剩余」还是「已用」？**  
一律按**还剩多少**显示（例如官网写已用 3%，这里是剩 97%）。

## 限制（简要）

- 千问目前只支持 **Token Plan 个人版**（不含团队版、Coding Plan）。
- 火山引擎的 **Coding Plan 额度需要先订阅该套餐**；账户余额、账单和套餐额度分别需要费用中心 / 方舟的只读权限，只授予其中一项时只显示对应部分。
- 节省计划没有查询剩余额度的公开接口。卡片里的「剩余 / 总额」是用订阅实例的总额减去账单里累计的抵扣金额**估算**出来的，账单是 T+1 的，可能和控制台有少量差异，需要账单只读权限。估算不出来时（例如账单缺字段或计划跨度太长），改为显示「本月节省计划抵扣」。
- 千问 / Cursor / Qoder 用的是各官网控制台接口，对方改版时可能暂时不可用。
- 登录态会过期，过期后在应用里重新登录一次即可。
- 凭据保存在本机应用数据里（仅当前用户可读），不会上传到作者服务器。

## 开发者

改完代码跑默认流程（测试 + debug 构建安装，装到 `/Applications` 并启动）：

```bash
./scripts/verify.sh                       # 默认 fast：测试 + debug 构建安装
./scripts/verify.sh full                  # 测试 + release 构建安装
./scripts/verify.sh test                  # 只跑测试
```

单独使用各脚本：

```bash
./scripts/test.sh                         # 单元测试
TEAM_ID=xxx ./scripts/build.sh            # 只构建
TEAM_ID=xxx ./scripts/install.sh          # 构建并安装
NO_SIGN=1 ./scripts/build.sh              # 编译检查（小组件无法加载）
./scripts/widget-preview.sh               # 小组件布局预览
```

目录概要：`App/` 主界面，`Widget/` 小组件，`Sources/QuotaCore/` 各厂商与共享逻辑，`Tests/` 测试，`scripts/` 脚本。

接入新厂商：在 `Sources/QuotaCore/Providers/` 实现 `QuotaProvider`，登记到 `ProviderRegistry`，如需出现在小组件再改 `WidgetSource`。设置界面会按凭据字段自动生成。

## 免责声明

仅用于查询**你自己账号**的套餐用量，请勿用于批量抓取或提供给第三方。相关接口由各厂商控制，可能变更。

千问控制台接口细节曾参考（MIT）：[CodexBar](https://github.com/steipete/CodexBar)、[tracking-llm-plan-usage](https://github.com/KS-OTO/tracking-llm-plan-usage)；本项目未引入第三方代码依赖。DeepSeek 使用官方公开余额接口。

## License

MIT，见 [LICENSE](LICENSE)。
