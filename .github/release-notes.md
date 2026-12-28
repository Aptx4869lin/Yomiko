**[简体中文](#中文) | [English](#english) | [日本語](#日本語)**

## 中文

需要 Apple 芯片的 Mac（M1 或更新）和 macOS 13 或更高版本。安装包**只含云端语音**，需要自己的 Azure 或 Speechify 密钥。本地 Kokoro 语音可以[另外加上](https://github.com/Aptx4869lin/Yomiko/blob/main/README.md#给安装包加上本地语音)，不用自己编译。

下载下面的 `Yomiko-*.zip`，解压后把 Yomiko 拖进「应用程序」再打开。

**已知问题**：这个安装包没有经过 Apple 公证，所以：

- **第一次打开会被 macOS 拦下。** 先关掉提示，再到「系统设置 → 隐私与安全性」，在靠下的位置点「仍要打开」。
- **需要允许「辅助功能」**，Yomiko 才能读取选中的文字。
- **每次更新后，上面两步通常要重做。** 如果「辅助功能」里已经有 Yomiko 却没反应，用「−」删掉再重新添加。
- **更新后 macOS 可能询问能否使用钥匙串里的密钥**，需要输入 Mac 的登录密码。
- **没有自动更新**，新版要自己回来下载。

安装包还没有在全新的 Mac 上实测过。详细步骤见 [README](https://github.com/Aptx4869lin/Yomiko/blob/main/README.md#下载安装包)。

## English

You need a Mac with Apple silicon (M1 or later) and macOS 13 or later. The download has **cloud voices only**: you need your own Azure or Speechify key. You can [add the local Kokoro voice](https://github.com/Aptx4869lin/Yomiko/blob/main/README.en.md#add-the-local-voice-to-the-download) separately, without building the app.

Download `Yomiko-*.zip` below, unzip it, drag Yomiko to Applications and open it.

**Known issues.** The app is not notarized by Apple, so:

- **macOS blocks it the first time.** Close the message, go to *System Settings → Privacy & Security*, scroll down and click *Open Anyway*.
- **It needs the Accessibility permission** to read the text you select.
- **Both steps are usually needed again after every update.** If Yomiko is already listed under Accessibility but does nothing, remove it with the − button and add it again.
- **After an update, macOS may ask whether Yomiko can use its key in the keychain.** This takes your Mac login password.
- **There are no automatic updates.** Come back here for new versions.

The download has not been tested on a clean Mac yet. See the [README](https://github.com/Aptx4869lin/Yomiko/blob/main/README.en.md#download-the-app) for the full steps.

## 日本語

Apple シリコン（M1 以降）の Mac と macOS 13 以降が必要です。ダウンロード版は**クラウド音声専用**です。自分の Azure または Speechify のキーが必要です。ローカル音声 Kokoro は[あとから追加](https://github.com/Aptx4869lin/Yomiko/blob/main/README.ja.md#ダウンロード版にローカル音声を追加する)でき、ビルドは不要です。

下の `Yomiko-*.zip` をダウンロードして展開し、Yomiko を「アプリケーション」に移動してから開いてください。

**既知の問題**：Apple の公証を受けていないため、次の点にご注意ください。

- **初回は macOS にブロックされます。** メッセージを閉じ、「システム設定 → プライバシーとセキュリティ」の下のほうにある「このまま開く」を押してください。
- 選択したテキストを読み取るために、**「アクセシビリティ」の許可が必要です。**
- **アップデートのたびに、通常は上の 2 つの操作がもう一度必要です。** 「アクセシビリティ」に Yomiko があるのに反応しない場合は、「−」で削除してから追加し直してください。
- **アップデート後、キーチェーンのキーを使ってよいか macOS が確認することがあります。** Mac のログインパスワードが必要です。
- **自動アップデートはありません。** 新しい版はこのページからダウンロードしてください。

まっさらな Mac での動作はまだ確認していません。詳しい手順は [README](https://github.com/Aptx4869lin/Yomiko/blob/main/README.ja.md#アプリをダウンロードする) をご覧ください。

---

