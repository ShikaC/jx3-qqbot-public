# Windows 本机部署脚本说明

这个目录用于「QQ 协议端（LuckyLilliaBot）和 AstrBot 都跑在同一台 Windows 主机」的部署。
没有云主机、没有 SSH 隧道：LuckyLilliaBot 和 AstrBot 通过本机回环 `127.0.0.1:6199` 连接。

> 协议端默认使用 **LuckyLilliaBot v9.0.13** 的纯协议模式（`direct`），无需注入本机日常桌面 QQ 客户端。

## 一键安装

普通用户不需要看本文件，直接双击项目根目录的 `install.cmd` 即可。
它按顺序做：

1. 找 / 装 Python 3.10+（没有就自动下载 3.12 并校验数字签名）
2. 建 `.venv` 并安装 AstrBot 与插件依赖
3. 初始化 AstrBot 实例（`.runtime\astrbot`）
4. 下载并校验 LuckyLilliaBot CLI（`.runtime\luckylillia`）
5. 生成 `deploy\windows-native\.env`
6. 从仓库内 `plugins\astrbot_plugin_jx3` 安装剑三插件，写入 AstrBot / 插件 / LLM 配置
7. 启动 AstrBot 与 LuckyLilliaBot，并打开 LuckyLilliaBot WebUI

## 脚本一览

| 脚本 | 说明 |
|---|---|
| `setup.ps1` | 一键安装 / 重新配置；支持 `-CheckOnly` 只检查环境 |
| `configure_instance.py` | 纯本地写配置（不联网、不调 JX3API） |
| `setup-luckylillia.ps1` | 同步 LuckyLilliaBot 的 `settings.json`、`plugins.json`（OneBot 11 反向 WS）与 `auth_token.txt` |
| `start.ps1` | 写配置 → 起 AstrBot → 起 LuckyLilliaBot，并打印两个 WebUI 地址 |
| `stop.ps1` | 只停本项目的 AstrBot 与 LuckyLilliaBot 进程树 |
| `status.ps1` | 查看 AstrBot 端口、LuckyLilliaBot 进程与 WebUI 端口 |
| `install-plugin.ps1` | 从仓库内 `plugins\astrbot_plugin_jx3` 复制 v3.7.1 插件快照 |
| `install-fork-plugin.ps1` | 旧入口兼容包装器，转发到 `install-plugin.ps1` |
| `get-ticket.ps1` | 从已开 Root 的安卓模拟器提取推栏 `ticket`（复制到剪贴板或写入配置） |
| `install-autostart.ps1` | 注册登录自启计划任务 `JX3QQBot-LuckyLillia` |
| `uninstall-autostart.ps1` | 取消自启计划任务 `JX3QQBot-LuckyLillia` |

> **登录与风控约定**：
>
> - `start.ps1` **不会**向 LuckyLilliaBot 传递 `--ntqq-account` 自动登录参数，避免无人工介入时高频重试触发 QQ 风控。
> - 不支持、也不要注册定时或循环的自动看门狗；登录与掉线恢复统一在 LuckyLilliaBot WebUI（默认 `http://127.0.0.1:3080`）或桌面端手动完成。
> - `LUCKYLILLIA_AUTH_TOKEN`：**必填**，从 <https://auth.luckylillia.com> 获取。安装时会在终端提示输入（留空会中止安装）；也可提前填在 `.env` 里，由 `setup-luckylillia.ps1` 自动同步到 `bin\llbot\data\plugin-data\@luckylillia-dev+plugin-nt-protocol\auth_token.txt`。`start.ps1` 每次启动都会用 `.env` 的值覆盖插件侧 Token，因此更换 Token 请改 `.env`，只在 WebUI 里改会在下次启动时被覆盖。

## 常用命令

```powershell
# 只检查环境，不改任何文件
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\setup.ps1 -CheckOnly

# 重新配置（换 Key / 换端口 / 重设后台密码）
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\setup.ps1 -Reconfigure

# 只安装不启动
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\setup.ps1 -NoStart

# 只重新安装固定版本插件
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\install-plugin.ps1

# 从已开 Root 的安卓模拟器提取推栏 ticket（请先在模拟器中登录推栏小号）
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\get-ticket.ps1

# 注册 / 取消登录自启（也可直接双击根目录 enable-autostart.cmd / disable-autostart.cmd）
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\install-autostart.ps1
powershell -ExecutionPolicy Bypass -File .\deploy\windows-native\uninstall-autostart.ps1
```

## `.env` 字段

`deploy\windows-native\.env` 由安装脚本生成，**不要提交、不要截图**。

| 字段 | 说明 |
|---|---|
| `LUCKYLILLIA_ROOT` | LuckyLilliaBot 运行目录（默认 `.runtime\luckylillia`） |
| `LUCKYLILLIA_LAUNCHER` | 启动模式：`cli`（默认，无窗后台）或 `desktop`（桌面 GUI） |
| `LUCKYLILLIA_WEBUI_HOST` | LuckyLilliaBot WebUI 监听地址（默认 `127.0.0.1`） |
| `LUCKYLILLIA_WEBUI_PORT` | LuckyLilliaBot WebUI 监听端口（默认 `3080`） |
| `LUCKYLILLIA_INSTANCE` | 实例名（默认 `default`，对应 `bin\llbot\data\instances\<实例名>`） |
| `LUCKYLILLIA_NTQQ_MODE` | NTQQ 模式：`direct`（默认，纯协议，无需本机 QQ）或 `native`（桥接独立 QQ） |
| `LUCKYLILLIA_NTQQ_PROTOCOL` | 纯协议模拟平台：`linux`（默认）/ `windows` / `macos` / `watch` |
| `LUCKYLILLIA_SIGN_CDN` | 可选：签名服务线路（`cf` / `china`），留空使用插件默认 |
| `LUCKYLILLIA_QQ_PATH` | 可选：仅 `native` 模式生效，独立 `QQ.exe` 路径（勿填日常大号 QQ） |
| `LUCKYLILLIA_AUTH_TOKEN` | **必填**：NTQQ 协议插件所需的 Auth Token，安装时未填会中止；更换 Token 需修改此处（启动时会同步到插件，覆盖 WebUI 中的改动） |
| `ONEBOT_WS_URL` | LuckyLilliaBot 连接本机 AstrBot 的反向 WS 地址（默认 `ws://127.0.0.1:6199/ws`） |
| `ONEBOT_WS_TOKEN` | LuckyLilliaBot 与 AstrBot 之间的连接令牌 |
| `ONEBOT_WS_PORT` | AstrBot 反向 WS 端口（默认 `6199`） |
| `ASTRBOT_ROOT` | AstrBot 实例目录（默认 `.runtime\astrbot`） |
| `ASTRBOT_DASHBOARD_PORT` | AstrBot 管理后台端口（默认 `6185`） |
| `ASTRBOT_DASHBOARD_PASSWORD` | 管理后台密码 |

## 注意事项

- 面向本机的 `.ps1` 必须保存为 **UTF-8 带 BOM**，否则 Windows PowerShell 5.1
  会把中文读成乱码并解析失败。
- 首次启动 LuckyLilliaBot CLI 时会自动下载 Node.js 运行时与 NTQQ / OneBot 11 插件，
  WebUI 可能需要等待数十秒至数分钟才会就绪，可查看 `.runtime\luckylillia\luckylillia-run.out.log`。
- 剑三插件从仓库内 `plugins\astrbot_plugin_jx3` 复制，不联网下载旧提交；
  原作者信息与 AGPL-3.0 许可证均保留。
- 改了 `ONEBOT_WS_TOKEN` 后，LuckyLilliaBot 与 AstrBot 需要重启才会用上新令牌。
- AstrBot 的「更新插件」可能升级到尚未验证的上游版本；需要恢复仓库快照时运行
  `install-plugin.ps1`。已有的功能开关、区服绑定、团队和避雷数据保存在插件本地
  SQLite 中，不会被安装脚本清除。
- 插件 v3.7.0+ 支持 LV1 / LV2 双令牌配置：`setup.ps1` 默认把 `-Jx3Token` 写入
  `jx3api_token_lv2`（同时覆盖 LV1 接口回退）；如需单独指定 LV1 令牌，可传入
  `-Jx3TokenLv1` 或在后台插件配置中填写。
