# 麦冲星分发说明

## 预览版

使用 [开发指南](Development.md) 中的 Sparkle 构建命令。预览版使用临时签名，保留 Hardened Runtime，并仅在该构建中启用动态库验证例外。它未经 Apple 公证。建议先在测试设备上验证首次安装与升级。

每次发布递增三段式版本号，分别生成首次安装用的 DMG 和 Sparkle 更新用的 ZIP。先验证安装包签名和 SHA-256，再发布版本对应的文件。确认 ZIP 可公开下载后，将同一批签名的 `appcast.xml`、`appcast.zh.xml` 和 `appcast.en.xml` 一起提交到仓库根目录。旧版通过第一份清单按系统语言选择说明。支持应用内语言选择的新版在每次检查时按当前界面语言读取中文或英文清单。三份清单指向同一个更新包。私钥应保存在钥匙串中，并另行安全备份。请勿将私钥上传到代码仓库、发布附件或日志。

## Developer ID 构建

`Release.sh` 用于不含预览更新器的独立构建，需要有效的 Developer ID Application 证书、钥匙串中的公证配置及显式的 `--submit` 参数。它会将 DMG 提交给 Apple 公证。本流程不能直接用于带有嵌套框架的预览版。

- [Apple 公证指南](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- [Sparkle 发布指南](https://sparkle-project.org/documentation/publishing/)
