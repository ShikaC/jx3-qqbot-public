# 使用说明

本文档面向第一次接触 QQ 机器人的用户。安装步骤见根目录 `README.md`。

本项目从仓库内快照安装
[qsc20001102/astrbot_plugin_jx3](https://github.com/qsc20001102/astrbot_plugin_jx3)
的 v3.7.1（提交 `da48579`）。逐条功能开关已合并到上游，原作者信息与 AGPL-3.0 许可证均保留。

## 1. 安装后发生了什么

安装脚本会在项目目录里生成这些内容（都已在 `.gitignore` 中，不会上传）：

```text
jx3-qqbot-public/
├─ .venv/                         # Python 虚拟环境（AstrBot 装在这里）
├─ .runtime/
│  ├─ astrbot/                    # AstrBot 实例：配置、会话、插件数据库
│  ├─ luckylillia/                # LuckyLilliaBot 运行目录、插件与实例数据
│  └─ downloads/                  # 安装包缓存
└─ deploy/windows-native/.env     # 端口、OneBot 令牌、Auth Token 与后台密码
```

## 2. 日常操作

| 操作 | 做法 |
|---|---|
| 启动 | 双击 `start.cmd` |
| 停止 | 双击 `stop.cmd`（可选，重启电脑后需要重新启动） |
| 查看状态 | 双击 `status.cmd`（或运行 `deploy\windows-native\status.ps1`） |
| 开启 / 取消开机自启 | 双击 `enable-autostart.cmd` / `disable-autostart.cmd` |
| 修改配置 | 编辑 `deploy\windows-native\.env` 后重新 `start.cmd` |
| 重新配置 Key | 双击 `install.cmd`，脚本会检测到已有配置并询问是否复用 |

## 3. 修改两个 Key

两个 Key 保存在两个地方：

- JX3API Token：`AstrBot 实例\data\config\astrbot_plugin_jx3_config.json` 的
  `jx3api_token_lv2`（以及可选的 `jx3api_token_lv1`）
- LLM API Key：`AstrBot 实例\data\cmd_config.json` 的 `provider_sources` 里

更推荐直接重新运行 `install.cmd`，按提示粘贴新的 Key，脚本会自动写入正确位置。

也可以直接在网页里改：打开 AstrBot 管理后台（`http://127.0.0.1:6185`）→
插件 → **剑网三插件管理** → **配置**，修改 JX3API LV1 / LV2 令牌；LLM API Key 在
AstrBot 的模型服务配置中修改。插件配置表单与功能开关管理页均在插件管理页中。

### 配置 LuckyLillia Auth Token 与扫码登录

首次安装并启动后，浏览器会自动打开 LuckyLilliaBot WebUI（默认 `http://127.0.0.1:3080`）：

1. 前往 <https://auth.luckylillia.com> 免费获取 Auth Token。安装脚本会提示输入并写入
   `deploy/windows-native/.env` 的 `LUCKYLILLIA_AUTH_TOKEN`（留空会中止安装）；
   之后每次运行 `start.cmd` 都会用 `.env` 的值同步覆盖插件侧 Token，所以更换 Token 请改 `.env`。
2. 在左侧「NTQQ 账号登录」使用 **QQ 小号** 扫码登录。
3. 为降低风控风险，脚本默认不自动重登；后续如遇到掉线，在 WebUI 手动扫码恢复即可。

### 换用其它 LLM

默认使用 DeepSeek。要用其它 OpenAI 兼容服务（如阿里云百炼、硅基流动、
自建 One-API 等），在 PowerShell 里运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\setup.ps1 `
  -LlmApiKey "你的Key" `
  -LlmBaseUrl "https://你的服务/v1" `
  -LlmModel "你的模型名" `
  -LlmProvider "openai" `
  -Reconfigure
```

### 配置推栏 Ticket（可选）

仅 `战绩`、`名剑排行`、`名剑统计`、`资历排行`、`在线`（以及 `属性`/`装备` 中的
在线状态）需要推栏 `ticket`；不常用这些指令时可以留空。

如需配置，推荐做法：

1. 在电脑上使用**安卓模拟器**（如 MuMu、雷电等），在模拟器设置里开启 **Root 权限**；
2. 在模拟器中安装并登录《剑网 3 推栏》APP（**强烈建议使用小号**，避免与你手机上的大号互相顶掉）；
3. 运行本仓库自带的提取脚本：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\get-ticket.ps1
```

脚本会自动识别模拟器并提取 `ticket`，复制到剪贴板（如果本机已初始化插件配置，也可直接选择写入 `jx3api_ticket`）。
提取完成后**直接关闭模拟器窗口即可，不要在推栏内点「退出登录」**，也不要在手机上再登录这个小号，否则 `ticket` 会失效。配置写入后重启或重载插件即可生效。

## 4. 在群里怎么用

### 剑三查询

第一次使用先在群里绑定区服：

```text
绑定区服 梦江南
```

之后直接发指令，例如：

```text
功能
角色 梦江南 某某角色
属性 梦江南 某某角色
资历 梦江南 某某角色
奇遇 梦江南 某某角色
物价 五行石 梦江南
沙盘 梦江南
新闻
```

### AI 聊天

是否让 AI 回话由 AstrBot 自己的唤醒规则和模型配置决定。插件不会接管聊天消息。
可在 AstrBot 管理后台设置唤醒前缀、会话开关，或只允许群内
`@机器人` 时触发对话。

机器人的人格（说话风格）可以在 `deploy/config/default-persona.txt` 里修改，
安装后重新运行 `install.cmd` 即可写入；也可以直接在 AstrBot 管理后台里改。

## 5. 管理后台

浏览器打开 `http://127.0.0.1:6185`（默认端口；被占用时以安装结束时打印的地址为准），
用安装结束时打印的账号密码登录，可以：

- 查看/修改模型与人格
- 查看会话、日志、插件状态
- 停用/启用插件
- 进入「插件 → 剑网三插件管理」，在“配置”中调整 LV1 / LV2 令牌、推栏标识与渲染设置
- 在“功能开关”中按 12 个功能分类或逐条指令启停功能；默认全部开启
- 在“接口缓存”和“图片缓存”中按需调整缓存时长或清理缓存

密码保存在 `deploy\windows-native\.env` 的 `ASTRBOT_DASHBOARD_PASSWORD`。

## 6. 常见问题

### 安装或首次启动很慢

首次要下载 Python、AstrBot 依赖（1~2 GB）和 LuckyLilliaBot CLI；LuckyLilliaBot
首次启动还会自动下载 Node.js 运行时与 NTQQ / OneBot 11 插件，可查看
`.runtime\luckylillia\luckylillia-run.out.log` 了解进度。
脚本默认使用清华 PyPI 镜像，下载失败会自动改用官方源。

### 扫码后机器人不在线

1. 运行 `status.cmd`（或 `status.ps1`），确认 `6185`（AstrBot 后台）、`6199`（OneBot WS）和 `3080`（LuckyLilliaBot WebUI）三个端口都在监听。
2. 打开 LuckyLilliaBot WebUI（`http://127.0.0.1:3080`），确认 NTQQ 账号已登录且 OneBot 11 反向 WS 已连接。
3. 在 AstrBot 后台确认 `aiocqhttp` 平台是启用状态。

### 查询提示失败

- 确认 JX3API Token 正确、剩余次数足够。
- 免费接口（如 `新闻`、`维护`）不消耗次数，可以先用它测试链路。
- 网络不稳定时脚本会自动重试；仍失败可稍后再试。

### 想让机器人少说话 / 多说话

AI 是否回话由 AstrBot 的唤醒规则决定。如果觉得频繁，可以在 AstrBot 后台调整
唤醒前缀或关闭对应群会话的 AI 能力，只保留剑三查询。

### 如何彻底卸载

1. 运行 `stop.cmd`。
2. 如注册过自启任务，运行 `disable-autostart.cmd`（或 `powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\uninstall-autostart.ps1`）。
3. 删除项目目录（包含 `.venv`、`.runtime`）。

## 7. 如何更新剑三插件

打开 AstrBot 管理后台 → 插件 → **剑网三插件管理**，可以使用 AstrBot 自带的
「更新插件」。它可能升级到尚未验证的上游版本；如需恢复固定版本，请运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\install-plugin.ps1
```

该脚本会重新安装仓库内 v3.7.1 快照，不会清除本地数据库中已保存的功能开关、区服绑定、团队和避雷数据。
