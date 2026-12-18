# harmonyos-linkflow

LinkFlow 是面向 HarmonyOS 7.0 的原生网络连接客户端。当前仓库仅包含初始化文件，尚无业务代码或可运行的工程。

## 联系开发者

- 开发者 qiulei
- 邮箱 [860332338@qq.com](mailto:860332338@qq.com)

## 目录

| 目录 | 用途 |
| --- | --- |
| [docs/](docs/) | 项目文档 |
| [design/](design/) | 设计稿与交互说明 |
| [app/](app/) | 客户端工程 |
| [tests/](tests/) | 测试用例与脱敏测试数据 |

## 分支

`main` 为默认分支。后续由 Gemini / Antigravity 在 `develop` 分支进行开发。

## 提交前检查

- 账号、密码、访问令牌、订阅链接、签名证书和密钥均应保存在仓库外。
- 提交前用 `git diff --cached` 检查暂存内容，尤其是 `build-profile.json5`、文档和测试数据。截图也需单独检查并脱敏。
