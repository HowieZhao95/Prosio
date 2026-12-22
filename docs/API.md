# 云端服务与数据流

Prosio 没有账户、订阅或月度配额。两个服务商的 Key 相互独立，可在「设置 → Cloud」中分别保存、测试或清除。测试 Key 会连接相应服务商。请勿将密钥写入源码或提交到仓库。

## OpenRouter

从 [OpenRouter](https://openrouter.ai/keys) 获取个人 Key。客户端通过 `OpenRouterClient` 直接请求 `https://openrouter.ai`。

- 听写时，客户端可发送本地转写文本及上下文做路由判断。需要云端转写时会发送录音。无需云端处理时使用本地结果。
- 润色、改写、问答和翻译会发送相应文本及必要上下文。截图翻译使用识别出的文字。
- 不配置 Key 仍可使用本机听写。希望避免听写内容发送到 OpenRouter 时，请清除该 Key。

## Soniox

从 [Soniox](https://console.soniox.com) 获取个人 Key。开启会议云端增强后，客户端通过 `SonioxClient` 将混合音频直接上传到 `https://api.soniox.com/v1`，创建转写任务并轮询结果。关闭增强即可保留本地处理流程。详见[会议转写](MEETING-INTEGRATION.md)。

第三方服务可能产生费用。数据处理、保留政策与模型限制以对应服务商的条款为准。
