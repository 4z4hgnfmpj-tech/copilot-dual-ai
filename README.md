# 协同助手 CoPilot

**DeepSeek + MiniMax 双模型协同的 iOS App。** 一个问题进去，两个模型按你选的策略接力 / 并行 / 互评，最后给你一份融合后的答案。

原生 SwiftUI 工程，源码 100% 开放，不带任何后端、不做遥测，API Key 只存在你自己手机的 Keychain 里。

---

## 目录

- [能干什么](#能干什么)
- [三步拿到 IPA](#三步拿到-ipa)
- [装到手机（4 种方式）](#装到手机4-种方式)
- [第一次打开怎么配](#第一次打开怎么配)
- [四种协同模式](#四种协同模式)
- [API 参数说明](#api-参数说明)
- [常见问题](#常见问题)
- [项目结构](#项目结构)
- [进阶：本地编译](#进阶本地编译)

---

## 更新记录

- **1.1.0**（build 3）
  - 新增能力层：联网搜索（DeepSeek/MiniMax 服务端执行）、MCP 客户端、手机本地工具、附件（照片/文本文件）
  - 新增工具审批弹窗：MCP 与本地敏感工具执行前需确认
  - 新增引用来源展示与工具调用记录
  - 设置页新增「能力」「MCP 服务器」两栏，模型支持下拉候选
- **1.0.1**（build 2）
  - 修复：输入时键盘无法收起 —— 新增键盘上方的「收起键盘」按钮、列表滑动即收键盘、发送后自动收起
  - 修复：API Key 只能填一个 —— 原来切换供应商时草稿会串号，现改为按供应商独立绑定，并加了显示/隐藏眼睛按钮与「已配置」状态提示
  - 修复：包内版本号不跟随文件名（现 App 内版本 = 文件名版本）

## 能干什么

| 能力 | 说明 |
| --- | --- |
| 双供应商 | DeepSeek（api.deepseek.com）+ MiniMax 国内站 / 国际站（api.minimaxi.com / api.minimax.io），设置页一键切换 |
| 四种协同模式 | 单模型 / 接力优化 / 并行双答+融合 / 互评改进，可自定义每个阶段的提示词 |
| 流式输出 | SSE 实时逐字显示，支持展开查看「思考过程」（DeepSeek reasoning_content、MiniMax reasoning_content） |
| 角色可视化 | 每个阶段单独一条气泡，带模型色标与「最终答案」高亮边框，一眼看出谁写的哪段 |
| Keychain 存储 | API Key 走 iOS Keychain，不写进 UserDefaults、不进代码 |
| 本地历史 | 会话存在沙盒 Documents/conversations.json，可带入上下文继续问 |
| 自检 | 设置页「测试连接」直接打一发 ping，区分 Key 错 / 模型名错 / 网络不通 |

---

## 三步拿到 IPA

你的情况：**免费 Apple ID + 没有 Mac**。所以走「GitHub 云端构建 → 未签名 IPA → 手机侧签」这条路。全程不需要 Apple 开发者账号。

### 步骤 1 · 把代码推到 GitHub

在 GitHub 新建一个仓库（**选 Public，公开仓库用 macOS runner 不消耗你的免费分钟数**；选 Private 也行，免费账户有 2000 分钟/月，macOS runner 按 10 倍算，约合 200 分钟/月）。

把本项目推上去：

```bash
cd copilot-dual-ai
git init
git add .
git commit -m "feat: 双模型协同 iOS App"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

> `.github/workflows/ios-unsigned-ipa.yml` 已经内置好了，推上去就能用。

### 步骤 2 · 跑 Actions 出包

进仓库 → 顶部 **Actions** → 左侧 **Build unsigned IPA** → 右侧 **Run workflow** → 直接点绿色按钮。

- macOS runner 拉 Xcode、编译 Release（真机 arm64）、打包成 `Payload/xxx.app` 再压成 `.ipa`
- 大约 **3～8 分钟**（看 GitHub 排队情况）
- 跑完在这次运行的 **Artifacts** 区域下载 `CoPilot-unsigned-ipa-1.0.0`
- ⚠️ 跑的是 **macos-15** runner：GitHub 已于 2026-11-02 退役 macos-14 镜像，用 macos-14 会因为拿不到 runner 而在几秒内被自动取消
- 仓库里另有一条 `.github/workflows/ios-unsigned-ipa-alt.yml`，走 `macos-latest` / `macos-15-intel`。arm64 队列紧张时跑那条更快（实测 macos-15-intel ��先拿到 runner）
- Artifacts 是 zip，解压后拿到 `CoPilot-1.0.0-unsigned.ipa`

> 不想每次都手动点？推一个 `v1.0.0` 这样的 tag，工作流会自动跑：`git tag v1.0.0 && git push origin v1.0.0`。

### 步骤 3 · 装到手机

见下一节。IPA 传到手机的方式随便：Airdrop、iCloud 云盘、微信文件传输助手、邮件都行。

### 更省事：一条命令全自动

不想手动建仓库、推代码、等编译？仓库自带自动化脚本，在**装了 git + curl + python3 的电脑上**：

§§§bash
export GITHUB_TOKEN=ghp_xxx
python3 scripts/github_release_ipa.py --repo my-copilot
§§§

它会依次完成：建公开仓库 → 推送代码 → 触发 Actions → 轮询编译 → 下载 artifact → 把未签名 IPA 放到 §dist/§ 目录。

Token 用 **fine-grained PAT**，勾选两个权限即可：
- Repository permissions → **Contents: Read and write**
- Repository permissions → **Workflows: Read and write**

fine-grained PAT 一般没有「建仓库」权限。那就先在浏览器手动新建一个**空**仓库（不要勾 README/.gitignore），再运行：

§§§bash
python3 scripts/github_release_ipa.py --repo my-copilot --owner <你的用户名> --existing
§§§

---

## 装到手机（4 种方式）

### 先说结论

| 工具 | 你的 iOS 版本 | 需要电脑？ | 有效期 | 推荐度 |
| --- | --- | --- | --- | --- |
| **TrollStore** | iOS 14.0 – 18.5（17 / 18 基本都在内） | 装 TrollStore 那一次要 | **永久** | ⭐⭐⭐⭐⭐ 最省心 |
| **SideStore** | iOS 14+ | 首次安装要一次 | 7 天，**自动续签** | ⭐⭐⭐⭐ 长期最稳 |
| **Sideloadly** | 任意 | Windows/Mac + 数据线 | 7 天，要手动重装 | ⭐⭐⭐ 有电脑最方便 |
| **AltStore** | 任意 | 需要一台常开着的电脑 | 7 天，自动续签 | ⭐⭐ 适合长期挂机 |

> **iOS 17 / 18 用户看这里**
> 巨魔 TrollStore 2.1.1 支持 **iOS 14.0 ~ 18.5**，你的 17/18 大概率能永久装。
> 先查「设置 → 通用 → 关于本机 → 软件版本」：
> - **≤ 18.5** → 走方案 A，永久安装，一次搞定，以后不用管
> - **18.6 以上 / iOS 19** → 巨魔暂时不支持，改走方案 B（SideStore，7 天自动续签），或以后上付费开发者账号

### 方案 A：TrollStore（能永久安装，首选）

TrollStore 利用 CoreTrust 漏洞绕过签名，装完就是永久的，**不需要每周重签**。

1. 确认你的系统版本在 **iOS 14.0 ~ 18.5**（超出范围 TrollStore 会提示不支持）
2. 打开 TrollStore 官方安装页，按提示走对应的漏洞利用方式（每个 iOS 版本入口不同）
3. 装好后打开 TrollStore → 左下角 **Settings** → 开启 **Show Sideloaded Apps**
4. 把 `.ipa` 传到手机（Safari 打开下载链接、或用「文件」App 选它）
5. 在 TrollStore 里点 **+** → 选中这个 `.ipa` → Install

### 方案 B：SideStore（全流程在手机上，最适合你）

SideStore 用手机本地的 Anisette 服务器完成签名，装好之后可以完全脱离电脑。

1. **一次性**：找一台 Windows 或 Mac，用 **Sideloadly** 或 **AltServer** 把 SideStore 本身装进手机
   - Sideloadly：连数据线 → 拖入 SideStore 的 ipa → 填你的 Apple ID → Start
2. 手机上装好 **WireGuard**（App Store 免费）
3. 打开 SideStore → 按引导生成 WireGuard 配置并连接
4. SideStore → **App Manager** → 右上角 **+** → 选本机「文件」里的 `CoPilot-1.0.0-unsigned.ipa` → 安装
5. 之后每次打开 SideStore，它会用你的免费 Apple ID **自动续签**，你只需要保证 WireGuard 是连着的

> 建议单独注册一个「小号」Apple ID 专门用来侧签，别用主 ID，避免触发苹果的风控。

### 方案 C：Sideloadly（Windows / Mac 最直接）

1. 电脑上装 [Sideloadly](https://sideloadly.io/)
2. iPhone 用数据线连电脑，手机上点「信任」
3. Sideloadly 里拖入 `.ipa`，填 Apple ID 和密码（**要用 App 专用密码**：苹果账号 → 登录与安全 → 双重认证 → 生成 App 专用密码）
4. 点 **Start**，装完拔线
5. 7 天后签名过期，重新走一遍第 3 步即可

### 方案 D：AltStore（需要电脑常开）

1. 电脑上装 AltServer 并保持运行，手机和电脑连同一个 Wi-Fi
2. 手机上装 AltStore（通过 AltServer 侧载）
3. 把 `.ipa` 传进「文件」App，AltStore → **My Apps** → 左上角 **+** → 选这个 ipa → 安装
4. AltStore 会用你的免费 Apple ID 在后台自动续签

### 免费 Apple ID 的三个硬限制

1. **签名 7 天过期**（TrollStore 方案不受影响）
2. **同时最多装 3 个**侧载 App（不含 AltStore/SideStore 本身）
3. **每周最多注册 10 个新的 App ID**——如果你频繁改 bundle id 或频繁重装，可能会被限流

---

## 第一次打开怎么配

1. 右上角 **⋯** → **设置**
2. **API Key**：
   - DeepSeek：到 [platform.deepseek.com](https://platform.deepseek.com) 充值后创建 Key（`sk-` 开头）
   - MiniMax：中国站 [platform.minimaxi.com](https://platform.minimaxi.com) / 国际站 [platform.minimax.io](https://platform.minimax.io)，Key 是 JWT 形态的长串
3. **MiniMax 的「接入区域」**：按你的账号所在平台选中国站还是国际站。**选错会 401/403**——国内账号的 Key 发到国际域名上认证不了
4. **模型名**：默认 `deepseek-v4-flash` 和 `MiniMax-M4`，按你的账号实际开通的模型改
5. 点 **测试连接**，两个都显示「连接成功」就绪了

> 想先确认 Key 和模型没问题、又不想装 App？仓库里有 `scripts/check_api.py`，在电脑上跑一次就行（见 [常见问题](#常见问题)）。

---

## 四种协同模式

在聊天页顶部菜单或首页直接选：

| 模式 | 流程 | 适合 |
| --- | --- | --- |
| **单模型** | 选中的那个模型直接回答 | 简单问题、赶时间、想省 token |
| **接力优化** | A 起草 → B 优化 →（轮数≥3）A 定稿 | 写代码、写方案，A 负责出思路 B 负责打磨 |
| **并行双答** | A、B 同时作答 → 融合模型合并成一份 | 想要「一份更全面的答案」，愿意多花一倍 token |
| **互评改进** | A 作答 → B 挑错并改写 →（轮数≥3）定稿 | 事实性要求高，怕模型一本正经胡说 |

**每个阶段的提示词都能改**（设置页 → 提示词模板），变量用双大括号：

- `{{prompt}}` 你的原始问题
- `{{draft}}` 上一阶段的产出
- `{{answerA}}` / `{{answerB}}` 并行模式下两个模型的回答

**角色可以自由配**：起草 / 优化 / 融合这三个位置各自选 DeepSeek 或 MiniMax。所以「DeepSeek 写代码、MiniMax 做评审」这种搭配，改一下设置就行。

轮数含义：接力和互评模式下，轮数 2 = 起草+优化，轮数 3 = 再加一轮定稿。

---

## API 参数说明

两个服务都是 **OpenAI 兼容协议**，App 统一用 `POST {base}/v1/chat/completions`。

| | DeepSeek | MiniMax |
| --- | --- | --- |
| 中国站 Base URL | `https://api.deepseek.com/v1` | `https://api.minimaxi.com/v1` |
| 国际站 Base URL | 同上 | `https://api.minimax.io/v1` |
| 推荐模型 | `deepseek-v4-flash`（快）/ `deepseek-v4-pro`（强） | `MiniMax-M4` / `MiniMax-M3.1-Flash` |
| 旧模型 | `deepseek-chat` / `deepseek-reasoner` 已于 2026-07-24 起标记弃用 | `MiniMax-M3` 仍在，但不支持调思考深度 |
| 思考控制 | `thinking: {"type": "enabled" \| "disabled"}` | `reasoning_effort: low\|medium\|high\|xhigh\|max`（M4 不允许关闭思考，强行 disabled 会 400） |
| 思考内容返回 | `delta.reasoning_content` | `delta.reasoning_content` |
| 鉴权 | `Authorization: Bearer sk-xxx` | `Authorization: Bearer <JWT>` |

App 的行为：

- DeepSeek：按设置页开关决定发 `thinking.enabled/disabled`
- MiniMax：只在设置了思考深度时才发 `reasoning_effort`，**永远不发 `thinking`**（M4 会因此报 400）
- 两边都发 `max_tokens`、`temperature`、`stream`
- Base URL 可以自己填任何 OpenAI 兼容端点（包括你自己在局域网跑的模型服务）

---

## 常见问题

**装不上 / 一打开就闪退？**
八成是签名问题。确认你的安装方式对应的流程走完了（SideStore 要连 WireGuard，AltStore 要电脑 AltServer 在跑）。TrollStore 则看系统版本是否在支持区间。

**能装上但打开闪退？**
签名过期（免费 ID 7 天）或描述文件失效。重新侧签一次。App 本身不会崩——如果重签后还崩，把日志发我。

**401 / 403？**
Key 错了、或者 **MiniMax 区域选错了**（国内 Key 发国际域名必然失败）。回设置页确认区域。

**404？**
Base URL 写错了。正确格式是 `https://api.deepseek.com/v1`（结尾带 `/v1`），不要写到 `/chat/completions`。App 里填 Base URL 就行，路径会自动拼。

**模型名报错？**
不同账号开通的模型不一样。用 `GET {base}/v1/models` 查你自己能用的模型名，填到设置页。

**429？**
限流或余额不足，等一会儿再试，或去平台充值。

**请求超时？**
MiniMax-M4 的思考比较慢。设置页把超时从默认 180 秒调大到 300 秒，或者把思考深度从 `max` 降到 `medium`。

**能不能在电脑上先验证 Key？**

```bash
export DEEPSEEK_API_KEY=sk-xxx
export MINIMAX_API_KEY=eyJ...
python3 scripts/check_api.py
```

会分别打 `/models` 和一发 `chat/completions`，把问题定位到具体是哪个供应商、哪种错误。

**App 会把我的提问发到哪？**
直接发给你填的那个 Base URL，App 不经过任何第三方服务器，也没有埋点。API Key 存在 Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），不进备份、不随换机迁移。

---

## 能力（工具）

v1.1.0 起，这个 App 不只是聊天壳了 —— 它有三种「动手能力」，可以在设置页逐个开关。

### ① 联网搜索 + 读网页（服务端执行，零额外 Key）

| 供应商 | 怎么实现 | 说明 |
| --- | --- | --- |
| DeepSeek | `deepseek-web-search` / `deepseek-read-url` 内置工具 | 只有 `deepseek-flash` 系列支持；搜索和抓取在 DeepSeek 服务端完成，回答带引用 |
| MiniMax | `web-search-20250305` 服务端工具 | 走 Anthropic Messages 协议（`/anthropic/v1/messages`） |

模型自己判断要不要搜。**不需要额外的搜索 API Key**，也不需要手机上的任何权限。

### ② MCP 客户端（连你自己的 MCP server）

设置页 →「MCP 服务器」→ 添加地址（`https://host/mcp`），App 会自动 `initialize` → `tools/list`，把服务器上的工具变成模型可调用的工具。

比如你在电脑上跑一个带 bash / 读写文件能力的 MCP server，App 就能用**同样的工具**——能力上限就是你给它开的那些。鉴权值存本机 Keychain。

> 协议：JSON-RPC over HTTP，兼容 `application/json` 与 SSE 两种响应。

### ③ 手机本地工具（App 自己执行）

| 工具 | 作用 | 是否需要确认 |
| --- | --- | --- |
| `calculator` | 计算数学表达式（函数、三角、log、π…） | 否 |
| `read_url` | 抓网页并提取正文 | 是 |
| `save_note` / `list_notes` | 存 / 读 App 内笔记库 | 存笔记需要确认 |
| `current_time` | 当前时间 | 否 |

MCP 工具默认**每次都要你点「允许」**，因为它可能在你的电脑上执行命令。

### 附件

输入框左边的 **＋** 可以加**照片**（自动压缩到长边 1600）或**文本文件**（txt / json / csv / 代码等，直接内联进对话）。模型支持多模态的话就能直接看图。

### 工具调用在界面上长什么样

模型发起工具调用时，气泡里会出现一条记录：工具名 + 参数 + 返回结果（可展开）。你点「允许」之后才会真正执行；不点就一直等着。

---

## 项目结构

```
copilot-dual-ai/
├── ios/
│   ├── CoPilot.xcodeproj/          # 可再生工程文件（含共享 scheme）
│   └── CoPilot/
│       ├── App/CoPilotApp.swift
│       ├── Core/
│       │   ├── Models.swift             # 供应商、模式、消息、会话、设置模型
│       │   ├── KeychainStore.swift      # API Key 存取
│       │   ├── SettingsStore.swift      # 设置持久化
│       │   ├── ConversationStore.swift  # 会话存储
│       │   ├── APIClient.swift          # OpenAI 兼容客户端（流式 + 非流式）
│       │   └── CollaborationEngine.swift # 协同编排
│       ├── Features/
│       │   ├── Chat/                    # 聊天页、消息气泡、历史
│       │   └── Settings/                # 设置页
│       ├── Resources/Assets.xcassets/   # 图标 + 主题色
│       └── Info.plist
├── scripts/
│   ├── build_unsigned_ipa.sh     # 构建未签名 IPA（CI 和本地 Mac 通用）
│   ├── gen_xcodeproj.py          # 重新生成 Xcode 工程
│   ├── github_release_ipa.py    # 一条命令：建仓库→编译→下载未签名 IPA
│   ├── push_via_api.py         # 用 Contents API 推代码（git 协议不稳时的备用）
│   ├── verify_project.py         # 工程结构校验（不需要 Xcode）
│   ├── make_icon.py              # 重新生成 App 图标
│   └── check_api.py              # API 自检
├── .github/workflows/ios-unsigned-ipa.yml
└── docs/
```

改动 Swift 文件后如果新增了文件，跑一次 `python3 scripts/gen_xcodeproj.py` 更新工程，再 `python3 scripts/verify_project.py` 校验。

---

## 进阶：本地编译

有 Mac 的话，本地出包更快（省掉排队）：

```bash
bash scripts/build_unsigned_ipa.sh
# 产物：dist/CoPilot-1.0.0-unsigned.ipa
```

有付费开发者账号的话，可以在 Xcode 里直接签名装到自己的设备：

```bash
open ios/CoPilot.xcodeproj
# Xcode → Signing & Capabilities → 选你的 Team
# 连上 iPhone → 选真机 → Cmd+R
```

---

## 参考

- DeepSeek API 文档：https://api-docs.deepseek.com/
- MiniMax 开放平台：https://platform.minimaxi.com/ （国内） / https://platform.minimax.io/ （国际）
- TrollStore：https://github.com/opa334/TrollStore
- SideStore：https://sidestore.io/
- AltStore：https://altstore.io/
- Sideloadly：https://sideloadly.io/
