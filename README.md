<div align="center">

<img src="docs/icon.png" width="112" alt="">

# Yomiko

**在 Mac 上选中文字，按 ⌥R，马上读给你听。**

简体中文 | [English](README.en.md) | [日本語](README.ja.md)

</div>

Yomiko 是一个免费的菜单栏小工具，用来朗读你选中的文字。默认使用开源语音模型
[Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)，声音直接在你的 Mac 上生成：不用注册、不花钱、不联网。
你也可以填入自己的密钥，改用微软 Azure 或 Speechify 的云端语音。

名字取自日语「読み」（yomi），意思是“读”。

> **安装前请注意**：目前没有现成的安装包，需要在终端里运行几条命令，自己编译，
> 也可以[交给 AI 智能体安装](#交给-ai-智能体安装)。

## 能做什么

- **大多数软件里都能用**：浏览器、PDF、笔记、聊天软件，只要文字能选中、能复制
- **自动识别中文、英语、日语**，中文里夹的英文单词也会读
- **开口快**：边生成边播放，不用等全文处理完
- **默认不上传**：使用本地语音时，文字不会离开你的 Mac
- **省内存**：本地模型闲置 10 分钟自动释放；使用云端语音时完全不加载
- **可以调整**：音色、语速、快捷键和界面语言（中文、英语、日语）都能在菜单里改

## 选本地还是云端？

| | 本地 Kokoro（默认） | 微软 Azure（可选） | Speechify（可选） |
|---|---|---|---|
| 联网 | 只有安装时需要 | 一直需要 | 一直需要 |
| 你的文字 | 留在本机 | 会发送给微软 | 会发送给 Speechify |
| 费用 | 免费 | Azure 的 F0 层每月免费 500K（50 万）字符，也可用付费资源 | 每月免费 333K（33.3 万）字符，也可用付费套餐 |
| 内存 | 使用时约 0.8 GB | 约 13 MB | 未实测，同样不加载本地模型 |
| 磁盘空间 | 约 3 GB | 几 MB | 几 MB |
| 准备工作 | 运行 `make setup` | 需要 Azure 账号和密钥 | 需要 Speechify 账号和密钥 |

内存数据在 8 GB 内存的 M1 Mac 上测得。

## 安装

需要 Apple 芯片的 Mac（M1 或更新），系统为 macOS 13 或更高版本。

> **未实测安装**：完整的安装流程，尤其是 `make setup`，还没有在全新的 Mac 上从头到尾实测过；
> 目前只测过用干净的代码副本编译。如果某一步失败，欢迎带上错误信息提交 issue。

### 交给 AI 智能体安装

如果你在用能在 Mac 上运行命令的 AI 智能体，例如 Claude Code 或 Codex，把下面这段话复制给它：

```text
请在这台 Mac 上安装 Yomiko：https://github.com/Aptx4869lin/Yomiko

1. 先阅读 README.md，确认这台电脑是 Apple 芯片，系统是 macOS 13 或更高版本。
2. 问我要用本地语音（免费、离线，约占 3 GB 磁盘空间），还是只用云端语音（微软 Azure 或 Speechify）。
3. 检查有没有 Xcode Command Line Tools；用本地语音的话，再检查有没有 Python 3.12 或 uv。
   缺什么先告诉我，我同意后再安装。
4. 把仓库克隆到我同意的文件夹。只有我选了本地语音才运行 make setup，然后运行 make install。
5. 打开 /Applications/Yomiko.app，告诉我怎么在「系统设置 → 隐私与安全性 → 辅助功能」里允许它，
   这一步由我自己操作。
6. 不要向我索要 Mac 密码或云端语音的密钥，我会自己输入，不会发到对话里。
7. 如果某一步失败，先把错误给我看并解释原因，再尝试别的办法。

装好后，告诉我怎么使用。
```

### 自己动手安装

**1. 安装工具**（装过的可以跳过）。打开「终端」，运行：

```bash
xcode-select --install
```

使用本地语音还需要 Python 3.12，可以从 [python.org](https://www.python.org/downloads/macos/) 下载，或者安装
[uv](https://docs.astral.sh/uv/)。

**2. 下载 Yomiko：**

```bash
git clone https://github.com/Aptx4869lin/Yomiko.git
cd Yomiko
```

**3. 下载本地语音**，约占 3 GB 磁盘空间。只想用云端语音的可以跳过这一步。

```bash
make setup
```

**4. 编译并安装：**

```bash
make install
```

**5. 打开「应用程序」里的 Yomiko**，在「系统设置 → 隐私与安全性 → 辅助功能」里允许它。
macOS 要求先授权，程序才能读取你在其他软件里选中的文字。

如果跳过了第 3 步，第一次打开时会直接弹出云端语音设置窗口，按[使用 Azure 语音](#使用-azure-语音)或[使用 Speechify 语音](#使用-speechify-语音)填好密钥就能用。

## 使用

选中一段文字，按 **⌥R**（Option + R）就开始读。再按一次停止，也可以在菜单里点「停止朗读」。
如果选中别的文字再按，就改读新的那段。

菜单栏图标表示当前状态：

| 图标 | 含义 |
|---|---|
| 沙漏 | 正在加载本地模型，约 10 秒 |
| 波形 | 就绪 |
| 喇叭 | 正在朗读 |
| 警告三角 | 出错了，点开可以看到原因 |

点击图标可以打开菜单，切换语音来源、换音色、调语速；快捷键和界面语言在「设置」里。界面默认跟随 macOS 的语言。

## 使用 Azure 语音

<img src="docs/azure-settings-zh.png" width="480" alt="云端语音设置窗口，可选择区域、粘贴密钥、试听和保存">

1. 在 [Azure 门户](https://portal.azure.com)新建「语音服务」资源，定价层选「**免费 F0**」。
2. 打开它的「密钥和终结点」页面，复制**密钥 1**，并记住所选的区域。
3. 在 Yomiko 菜单里点「语音来源 → 设置云端语音…」，服务选「微软 Azure」，选择相同的区域，粘贴密钥。
4. 点「试听」，听到声音后点「保存并使用」。

**多语言音色（默认关闭）**：平时每种语言用各自的音色。如果文字里混着几种语言，可以在「音色 → 多语言音色」里选一个，
中文、英语、日语就都由它来读。**多语言音色读日语的效果不理想**，主要读日语的话建议不要开启。
Yomiko 会为 Azure 标明每句的语言，每处标记约多算 30 个字符的用量。

菜单里的圆环显示本月额度用了多少，具体数字在它的子菜单里：到 80% 变橙色，到 95% 变红色，超过 95% 前会先询问你。

<img src="docs/usage-zh.png" width="380" alt="用量圆环：平时蓝色，超过 80% 橙色，超过 95% 红色">

**使用付费资源**：如果你的 Azure 资源是付费的 S0，在云端语音设置窗口把「类型」改成「付费 S0」，再填一个每月上限，例如 `2M`。
留空表示不限制，这时菜单只显示用量，不显示百分比，也不会提醒。
**这个上限只是 Yomiko 的提醒，不能阻止 Azure 扣费**，控制花费请在 Azure 后台设置预算提醒。

有两点要知道：

- Azure 把每个汉字算作 2 个字符，所以免费额度约等于 25 万个汉字。
- 圆环只统计 Yomiko 自己的用量。如果这个密钥还用在别处，可以在菜单里校准。

## 使用 Speechify 语音

1. 在 [Speechify 开发者平台](https://platform.speechify.ai/api-keys)注册或登录，新建一个 API 密钥。
2. 在 Yomiko 菜单里点「语音来源 → 设置云端语音…」，服务选「Speechify」，粘贴密钥。
3. 点「试听」，听到声音后点「保存并使用」。

Yomiko 使用 Simba 3.5 模型，因为 Speechify 的其他模型不支持中文和日语。它的免费额度是每月 333K 字符；
Speechify 宣传的 500K 是旧模型的额度。每个汉字只算 1 个字符。

音色菜单里只列出 Speechify 为每种语言推荐的音色，以及你自己克隆的音色。用量圆环和每月上限与 Azure 的用法相同，各自统计。
**上限同样只是提醒，不能阻止 Speechify 扣费。**

## 隐私

- 使用本地语音时，文字只在你的 Mac 上处理，不会发送到任何地方。
- 使用云端语音时，选中的文字会发送给你选择的服务商：微软或 Speechify。只有你主动设置并切换后才会这样。
- Yomiko 不保存朗读内容，也没有任何统计或跟踪。
- 云端语音的密钥保存在 macOS 钥匙串里，不写入文件。
- 有的软件不提供选中的文字，这时 Yomiko 会模拟一次 ⌘C，随后还原剪贴板。

## 常见问题

**按 ⌥R 没反应**：先检查「辅助功能」里是否允许了 Yomiko。如果已经允许，用「−」把它删掉再重新添加。
重新编译后经常需要这样做，因为 macOS 会把新版当成另一个程序。

**⌥R 被别的软件占用**：在菜单里点「设置 → 更改快捷键…」，换一个组合。

**第一次朗读很慢**：本地模型在启动时和闲置 10 分钟后都要重新加载，约 10 秒。

**有些文字读不了**：无法选中的文字读不了，例如图片里的字。

**其他问题**：查看日志 `~/Library/Logs/Yomiko.log`，或者提交 issue。日志里可能有你电脑上的文件路径，分享前请先看一遍。

## 卸载

如果用过云端语音，先在云端语音的设置窗口里点「删除密钥」。退出 Yomiko，然后删除 `/Applications/Yomiko.app` 和
`~/Library/Application Support/Yomiko`。

---

## 开发

```bash
make test    # 全部测试，不需要模型、网络或密钥
make run     # 编译、安装并重启程序
make build   # 生成 build/Yomiko.app
```

程序由三部分组成：Swift 菜单栏程序（也负责云端语音）、启动和卸载模型的 `supervisor.py`、加载模型并播放的 `worker.py`。
后两个只在使用本地语音时运行。本地语音使用 CPU；GPU 稍快，但要占约 2.2 GB 内存。

程序默认使用临时签名。如果不想每次编译后重新授权，可以用自己的证书签名：在 `local.mk`（不会被 Git 记录）里写上
`SIGN_IDENTITY = Apple Development: …`。

界面文字用 `tr("中文", "English", "日本語")` 把三种语言写在一起。

<details>
<summary>设置文件</summary>

`~/Library/Application Support/Yomiko/settings.json`：

| 键 | 默认值 | 说明 |
|---|---|---|
| `source` | `local` | 语音来源，`local`、`azure` 或 `speechify` |
| `chineseVoice` | `zf_xiaoni` | 本地中文音色，也用来读中文里夹的英文 |
| `englishVoice` | `af_heart` | 本地英语音色 |
| `japaneseVoice` | `jf_alpha` | 本地日语音色 |
| `speed` | `1.0` | 语速 |
| `language` | `auto` | 界面语言：`auto`、`zh`、`en` 或 `ja` |
| `idleMinutes` | `10` | 闲置几分钟后释放本地模型，`0` 表示不释放 |
| `azureRegion`、`azureVoices` | | 在程序里设置 |
| `azureSingleVoice` | | 多语言音色，留空表示按语言换音色 |
| `azurePaid`、`azureMonthlyLimit` | | 资源类型和付费资源的每月上限，在程序里设置 |
| `speechifyVoices`、`speechifyPaid`、`speechifyMonthlyLimit` | | Speechify 的音色、套餐类型和每月上限，在程序里设置 |
| `hotKey` | ⌥R | 在程序里设置 |

</details>

## 许可证

[MIT](LICENSE)。Yomiko 是独立项目，与 Kokoro 的作者、微软和 Speechify 均无关联。

模型和 Python 依赖在安装时下载，不包含在本仓库中，各有自己的许可证：例如 Kokoro-82M 是 Apache-2.0，
phonemizer-fork 是 GPL-3.0。如果要分发包含它们的安装包，请先确认许可证要求。
