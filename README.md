<p align="center"><img src="icon-1024.png" width="128" alt="Tarjuman icon"></p>

<h1 align="center">Tarjuman · ترجمان</h1>

<p align="center">Live subtitles and translation for any meeting on your Mac.<br>Free, on-device, and nothing is recorded.</p>

<p align="center"><img src="preview-live.png" width="560" alt="Tarjuman translating a meeting"></p>

## What it does

- Listens to the sound your Mac plays: Zoom, Teams, Google Meet, YouTube, anything. It works with headphones too.
- Shows what people say, and the translation right under it, in a small floating window.
- Speech recognition and translation run on your Mac with Apple's built-in models. No account, no internet after the first language download, no recording.
- Around 20 languages to listen to and to translate into, including English, Arabic, French, German, Spanish, Turkish, Chinese and Japanese.
- The window hides itself from screen sharing.
- Save the whole conversation as a .txt file (Documents › Tarjuman) or copy it, any time.
- Optional: turn on the mic button to also capture your own voice, marked as “Me” in the transcript.
- If listening stops (your Mac sleeps, you plug in a display), it starts again on its own.
- The interface follows your Mac's language: Arabic or English.

## Install

**With Homebrew:**

```sh
brew install --cask mohmedmedht2015-crypto/tarjuman/tarjuman
```

**Or download it:**

**Needs:** a Mac with Apple silicon (M1 or newer) and macOS 26.4 or newer.

1. Download **Tarjuman.zip** from the [latest release](../../releases/latest).
2. Open the zip and drag **Tarjuman** into your **Applications** folder.
3. Open Tarjuman. macOS will say it can't verify the developer, because the app is not notarized. Click **Done**.
4. Go to **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to Tarjuman.
5. Press **Start** in Tarjuman. Allow **Screen & System Audio Recording** when macOS asks, then quit and reopen the app.

The first time you pick a language, macOS downloads it once.

## Use

- **Start / Stop:** the button at the bottom, or ⌘ Space.
- **Languages:** click the language names at the top.
- **Move:** drag the top bar. **Resize:** drag the corner at the bottom right.
- **Save:** the download button saves the conversation to Documents › Tarjuman. The copy button copies it.
- **Hide:** the **–** button. Click the Dock icon or the menu bar icon to bring it back.

## Feedback

Something not working, or an idea? [Open an issue](../../issues/new/choose), or use **Report a problem** in Tarjuman's menu bar icon. No GitHub account? Message me at **@mdesigner07** on X, LinkedIn or Instagram.

## Build from source

```sh
git clone https://github.com/mohmedmedht2015-crypto/Tarjuman.git
cd Tarjuman
./build.sh            # builds ~/Applications/Tarjuman.app
```

Needs Xcode 26.4 or newer. Set `SIGN_ID` to your signing identity if you have one.

---

## بالعربي

ترجمان بيسمع أي صوت طالع من الماك (ميتنج، فيديو، أي حاجة) حتى لو لابس سماعة، ويكتبلك الكلام وترجمته في شباك صغير فوق كل البرامج. مجاني، وكله شغال على جهازك، ومش بيسجّل حاجة.

**التثبيت:** نزّل Tarjuman.zip من صفحة Releases، وافتحه، واسحب البرنامج لفولدر Applications. أول مرة تفتحه، روح System Settings › Privacy & Security ودوس **Open Anyway**. ولما تدوس «ابدأ الترجمة»، وافق على إذن تسجيل الشاشة والصوت، واقفل البرنامج وافتحه تاني.

محتاج ماك بمعالج Apple (M1 أو أحدث) و macOS 26.4 أو أحدث.

**فيه مشكلة أو عندك فكرة؟** افتح [Issue](../../issues/new/choose)، أو دوس «أبلغ عن مشكلة» من أيقونة ترجمان فوق في المنيو بار. معندكش حساب GitHub؟ ابعتلي على **@mdesigner07** في X أو لينكد إن أو إنستجرام.

## License

MIT © 2026 Mohammad Medhat. استخدمه وعدّل عليه براحتك، بس اذكر اسمي.
