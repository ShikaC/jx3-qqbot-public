## 改动内容

请简要说明本次改动解决了什么问题。

## 验证

- [ ] 已运行 `git diff --check`
- [ ] 已运行 Python 语法检查
- [ ] 已运行 PowerShell 脚本解析
- [ ] 已运行 `python -m unittest discover -s tests -v`（在 `plugins/astrbot_plugin_jx3` 下）
- [ ] 已运行 `node --test tests/test_features_webui.js`（在 `plugins/astrbot_plugin_jx3` 下）
- [ ] 涉及界面时已实际检查交互和状态保存

## 安全检查

- [ ] 没有提交 Token、密码、QQ 登录态、真实群号或未脱敏日志
- [ ] 没有修改或重新打包 LuckyLilliaBot
- [ ] 插件改动保留了原作者信息、上游链接和 AGPL-3.0 许可证
- [ ] 如果更新了插件快照，`THIRD_PARTY_NOTICES.md` 和文档中的版本信息已同步
