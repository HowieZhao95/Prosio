# Prosio

Prosio 是一款开源免费的 macOS 效率工具，提供语音输入、会议转写、截图标注、录屏、演示、每日便签和菜单栏整理。无需注册 Prosio 账户或购买订阅。

## 开始使用

安装后，从菜单栏打开 Prosio。首次使用麦克风、屏幕录制等功能时，按需授予系统权限。可以跳过云端设置，直接使用本机听写和本地会议稿。

| 功能 | 需要的凭据 |
| --- | --- |
| 本机听写、本地会议转写、截图标注、录屏、演示、便签、菜单栏整理 | 无 |
| 云端听写、润色、改写、问答和截图翻译 | 自备 OpenRouter API Key |
| 会议云端增强 | 自备 Soniox API Key |

在「设置 → Cloud」中分别配置需要的 Key。密钥保存在 macOS 钥匙串中。启用云端功能时，Mac 直接向对应服务商发送相关内容，费用和使用限制由服务商决定。详见[云端服务与数据流](docs/API.md)。

## 从源码构建

需要 macOS 26 或更高版本、Xcode 26 和 XcodeGen。先按[开发签名说明](docs/DEV_SIGNING.md)配置本机签名，再执行以下命令。

```sh
./scripts/bootstrap-fluidaudio.sh
xcodegen generate --spec project.yml
xcodebuild -project Prosio.xcodeproj -scheme Prosio -destination 'platform=macOS' build
swift test --package-path Packages/ProsioKit
```

首次构建会下载固定版本的 FluidAudio。无需部署服务器或数据库。更多测试步骤见[构建指南](docs/BUILD-MACOS.md)。

## 许可

项目采用 [MIT 许可证](LICENSE)。第三方组件的许可见[第三方声明](THIRD_PARTY_NOTICES.md)。
