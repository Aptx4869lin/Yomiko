<div align="center">

<img src="docs/icon.png" width="112" alt="">

# Yomiko

**Select text anywhere on your Mac, press ⌥R, and hear it.**

[简体中文](README.md) | English | [日本語](README.ja.md)

</div>

Yomiko is a small, free menu bar app that reads the selected text aloud. By default the speech is made on your own
Mac by the open [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) voice model: no account, no fee, no internet.
If you prefer, it can use Microsoft Azure or Speechify voices with your own key instead.

The name comes from the Japanese 読み (*yomi*), "reading".

> **Before you install:** you can [download the app](#download-the-app), but it has cloud voices only, and macOS blocks
> it the first time because it is not notarized by Apple. For the local voice, [add it afterwards with a
> few commands](#add-the-local-voice-to-the-download), without building the app, or
> [let an AI agent do it](#let-an-ai-agent-do-it).

## What it does

- **Works in most apps**: browsers, PDFs, notes, chat; anywhere you can select and copy text
- **Chinese, English and Japanese**, detected automatically, including English words inside Chinese text
- **Starts quickly**: playback begins while the rest is still being made
- **Private by default**: with the local voice, the text never leaves your Mac
- **Light**: the local model is unloaded after 10 idle minutes; with a cloud voice it is not loaded at all
- **Adjustable**: voice, speed, shortcut and menu language (English, Chinese, Japanese) can be changed

## Local or cloud?

| | Local Kokoro (default) | Microsoft Azure (optional) | Speechify (optional) |
|---|---|---|---|
| Internet | Only during installation | Always | Always |
| Your text | Stays on your Mac | Is sent to Microsoft | Is sent to Speechify |
| Cost | Free | Free up to 500K (500,000) characters a month on Azure's F0 tier; paid resources work too | Free up to 333K (333,000) characters a month; paid plans work too |
| Memory | About 0.8 GB while in use | About 13 MB | Not measured; the local model is not loaded either |
| Disk space | About 3 GB | A few MB | A few MB |
| Setup | `make setup` | An Azure account and key | A Speechify account and key |

Memory was measured on an M1 Mac with 8 GB.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 13 or later.

> **Not fully tested:** neither the download nor the complete installation from source, `make setup` in particular, has
> been tried from start to finish on a clean Mac. Building the app from a fresh copy has been tested. If a step fails, please open an issue
> with the error message.

### Download the app

For people who only want a cloud voice. No Terminal needed, but you need your own [Azure](#use-azure-voices) or
[Speechify](#use-speechify-voices) key.

1. Download `Yomiko-*.zip` from the [release page](https://github.com/Aptx4869lin/Yomiko/releases/latest), unzip it and drag Yomiko to
   Applications.
2. Open Yomiko. macOS says that it cannot verify the app. Close the message.
3. Go to *System Settings → Privacy & Security*, scroll down to Yomiko, click *Open Anyway* and confirm.
4. Allow Yomiko under *System Settings → Privacy & Security → Accessibility*, then enter your cloud voice key in the
   window that opens.

**Known issues with the download.** Notarization needs a paid Apple developer account, and this app does not have it, so:

- **macOS blocks it the first time**, and you have to allow it as in step 3. Do this only for a file from this
  repository's release page.
- **After every update you usually have to allow it again, and renew the Accessibility permission**, because macOS sees
  the new version as a different app. If Yomiko is already listed but does nothing, remove it with the − button and add
  it again.
- **After an update, macOS may ask whether Yomiko can use its key in the keychain.** Enter your Mac login password and
  choose *Always Allow*.
- **There are no automatic updates or reminders.** Check the release page for new versions.
- **The local voice is not included**, but you can [add it](#add-the-local-voice-to-the-download).

### Add the local voice to the download

You do not have to build the app, but it cannot download the voice by itself yet. You install the Python environment and
the model in Terminal, about 3 GB on disk.

1. Have the Xcode Command Line Tools (run `xcode-select --install`) and
   [Python 3.12](https://www.python.org/downloads/macos/) or [uv](https://docs.astral.sh/uv/).
2. In Terminal, run:

```bash
git clone https://github.com/Aptx4869lin/Yomiko.git
cd Yomiko
make setup
```

3. In the Yomiko menu, choose *Voice Source → Local Kokoro*.

### Let an AI agent do it

If you use a coding agent that can run commands on your Mac, such as Claude Code or Codex, paste this:

```text
Install Yomiko on this Mac from https://github.com/Aptx4869lin/Yomiko

1. Read README.en.md first. Check that this is an Apple silicon Mac with macOS 13 or later.
2. Ask me whether I want the local voice (free and offline, about 3 GB on disk) or only a cloud voice (Microsoft Azure or Speechify).
3. Check for the Xcode Command Line Tools and, for the local voice, Python 3.12 or uv.
   Tell me what is missing and ask before installing it.
4. Clone the repository into a folder I agree to. Run "make setup" only if I want the local voice,
   then run "make install".
5. Open /Applications/Yomiko.app and tell me how to allow it under
   System Settings > Privacy & Security > Accessibility. I will do that step myself.
6. Do not ask for my Mac password or cloud voice key. I will enter them myself, never in this chat.
7. If a step fails, show me the error and explain it before trying something else.

When you are done, tell me how to use Yomiko.
```

### Do it yourself

This builds the app from source. See [For developers](#for-developers) for how to keep permissions between builds.

**1. Install the tools**, if you do not have them yet. In Terminal:

```bash
xcode-select --install
```

The local voice also needs Python 3.12, from [python.org](https://www.python.org/downloads/macos/) or
[uv](https://docs.astral.sh/uv/).

**2. Download Yomiko:**

```bash
git clone https://github.com/Aptx4869lin/Yomiko.git
cd Yomiko
```

**3. Download the local voice**, about 3 GB on disk. Skip this if you only want a cloud voice.

```bash
make setup
```

**4. Build and install the app:**

```bash
make install
```

**5. Open Yomiko** from the Applications folder and allow it under
*System Settings → Privacy & Security → Accessibility*. macOS requires this before an app may read the text you
select in other apps.

If you skipped step 3, the cloud voice window opens at first launch. Enter your key as described in
[Use Azure voices](#use-azure-voices) or [Use Speechify voices](#use-speechify-voices) and Yomiko is ready.

## Use

Select some text and press **⌥R** (Option + R). Press it again to stop, or choose *Stop Reading* in the menu.
If you select something else and press it, Yomiko switches to the new text.

**Read on Selection (off by default).** Turn it on in the menu, and text is read as soon as you select it with the mouse, by dragging or by
double- or triple-clicking. Select the same text again to hear it from the beginning, and press ⌥R to stop. Text longer than 5,000 characters
is read only with ⌥R. Text that you select just to copy is read too, and with a cloud voice it is sent to the service and counts toward your quota, so turn this on only when you need it.

The icon in the menu bar shows what is going on:

| Icon | Meaning |
|---|---|
| Hourglass | Loading the local model, about 10 seconds |
| Waveform | Ready |
| Speaker | Reading |
| Warning triangle | Something went wrong; click it for the reason |

Click the icon to change the voice source, voice and speed. The shortcut and menu language are under *Settings*. The menu follows the language of
macOS and is available in English, Chinese and Japanese.

## Use Azure voices

<img src="docs/azure-settings-en.png" width="480" alt="The Azure settings window with region, key, test and save buttons">

1. In the [Azure portal](https://portal.azure.com), create a **Speech** resource and choose the **Free F0** pricing tier.
2. Open its **Keys and Endpoint** page and copy **KEY 1**. Remember the region.
3. In Yomiko, open *Voice Source → Set Up Cloud Voice…*, choose *Microsoft Azure* and the same region and paste the key.
4. Press *Test* to hear it, then *Save and Use* to switch to Azure.

**Multilingual voice (off by default).** Normally each language has its own voice. For text that mixes languages, choose
a voice under *Voice → Multilingual Voice*. It then reads Chinese, English and Japanese alike.
**Japanese does not sound good with these voices**, so leave this off if you mostly read Japanese.
Yomiko marks the language of each sentence for Azure, which adds about 30 characters per mark to the usage.

A ring in the menu shows how much of this month's quota is used, with the numbers in its submenu. It turns orange at 80 % and red at 95 %, and Yomiko asks
before going past 95 %.

<img src="docs/usage-en.png" width="380" alt="The usage ring: blue normally, orange over 80 %, red over 95 %">

**Paid resources.** If your Azure resource uses the paid S0 tier, set *Plan* to *Paid S0* in the cloud voice window and
enter a monthly limit, such as `2M`. Leave it empty for no limit; the menu then shows only the count, and Yomiko does not
warn you. **The limit is only a reminder and cannot stop Azure from charging you.** To control costs, set up a budget
alert in Azure.

Two things to know:

- Azure counts each Chinese character, including kanji, as two, so the free quota is about 250,000 of them.
- The ring counts only what Yomiko sends. If you use the key elsewhere too, correct the number from the menu.

## Use Speechify voices

1. Sign up for or sign in to the [Speechify developer platform](https://platform.speechify.ai/api-keys) and create an API key.
2. In Yomiko, open *Voice Source → Set Up Cloud Voice…*, choose *Speechify* and paste the key.
3. Press *Test* to hear it, then *Save and Use* to switch to Speechify.

Yomiko uses the Simba 3.5 model, because Speechify's other models do not support Chinese and Japanese. Its free quota is
333K characters a month; the 500K that Speechify advertises is for the older models. Each Chinese character or kanji
counts as one.

The voice menu lists the voices Speechify recommends for each language and any you have cloned yourself. The usage ring
and monthly limit work as they do for Azure and are counted separately. **Here too, the limit is only a reminder and
cannot stop Speechify from charging you.**

## Privacy

- With the local voice, your text is processed on your Mac and never sent anywhere.
- With a cloud voice, the selected text is sent to the service you chose: Microsoft or Speechify. This happens only after you set it up and switch to it.
- Yomiko does not write what it reads to disk, and has no analytics or tracking.
- Sound from a cloud voice stays in memory (up to 50 MB), so reading the same text again sends nothing and costs nothing. It is cleared after 10 idle minutes and when you quit.
- Cloud voice keys are kept in the macOS keychain, not in a file.
- If an app does not share its selection, Yomiko briefly sends ⌘C and then restores your clipboard.

## Troubleshooting

**⌥R does nothing.** Check that Yomiko is allowed under Accessibility. If it already is, remove it from the list with
the − button and add it again. This is often needed after rebuilding, because macOS sees the new build as a different app.

**⌥R is taken by another app.** Choose another shortcut with *Settings → Change Shortcut…*.

**The first reading is slow.** The local model needs about 10 seconds to load at start and after 10 idle minutes.

**Some text cannot be read.** Text you cannot select, such as text in an image, is out of reach.

**Something else.** Look in `~/Library/Logs/Yomiko.log`, or open an issue. The log may contain file paths from your
Mac, so check it before sharing.

## Uninstall

If you used a cloud voice, first press *Delete Key* in its settings window. Quit Yomiko, then delete
`/Applications/Yomiko.app` and `~/Library/Application Support/Yomiko`.

---

## For developers

```bash
make test    # all tests; no model, network or API key needed
make run     # build, install and restart the app
make build   # build/Yomiko.app
make package # the zip for a public release
```

```
Yomiko (Swift)  ──JSON lines──  supervisor.py  ──JSON lines──  worker.py
menu, shortcut, selection, cloud     starts and unloads             Kokoro, playback
```

Each process exits when the one before it goes away. The Python processes run only with the local voice, which uses
the CPU; the GPU is slightly faster but needs about 2.2 GB.

The app is signed ad hoc by default. To keep the Accessibility permission between builds, sign with your own
certificate: put `SIGN_IDENTITY = Apple Development: …` in `local.mk`, which git ignores.

To publish a version, update `VERSION`, merge it into `main` and push a matching tag, such as `v0.1.0`. GitHub Actions
then tests, packs and publishes it. Public downloads are always signed ad hoc, because the name of a personal
certificate contains an email address.

Interface texts are written in all three languages where they are used, with `tr("中文", "English", "日本語")`.

<details>
<summary>Settings file</summary>

`~/Library/Application Support/Yomiko/settings.json`:

| Key | Default | |
|---|---|---|
| `source` | `local` | `local`, `azure` or `speechify` |
| `chineseVoice` | `zf_xiaoni` | local voice, also used for English words inside Chinese text |
| `englishVoice` | `af_heart` | local voice |
| `japaneseVoice` | `jf_alpha` | local voice |
| `speed` | `1.0` | |
| `language` | `auto` | menu language: `auto`, `en`, `zh` or `ja` |
| `readOnSelect` | `false` | read text as soon as it is selected |
| `idleMinutes` | `10` | unload the local model after this long; `0` keeps it loaded |
| `azureRegion`, `azureVoices` | | set from the app |
| `azureSingleVoice` | | multilingual voice for everything; empty for a voice per language |
| `azurePaid`, `azureMonthlyLimit` | | plan and monthly limit of a paid resource, set from the app |
| `speechifyVoices`, `speechifyPaid`, `speechifyMonthlyLimit` | | Speechify voices, plan and monthly limit, set from the app |
| `hotKey` | ⌥R | set from the app |

</details>

## License

[MIT](LICENSE). Yomiko is an independent project, not affiliated with the authors of Kokoro, Microsoft or Speechify.

The model and Python packages are downloaded during setup and are not part of this repository. They have their own
licenses: Kokoro-82M is Apache-2.0, and phonemizer-fork, for example, is GPL-3.0. Check them before distributing a
bundle that includes them.
