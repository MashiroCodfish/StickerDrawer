# Sticker Drawer

[简体中文](README.md) | **English**

**Send your favorite Telegram stickers in other apps.**

<table>
  <tr>
    <td align="center" width="31.6%"><img src="demo/qq.gif" width="100%" alt="Dragging a sticker into a QQ chat"></td>
    <td align="center" width="31.6%"><img src="demo/x.gif" width="100%" alt="Sending an animated cat sticker in an X direct message"></td>
    <td align="center" width="36.8%"><img src="demo/messages.gif" width="100%" alt="Dragging and sending a sticker in iMessage"></td>
  </tr>
  <tr>
    <td align="center"><strong>QQ</strong></td>
    <td align="center"><strong>X</strong></td>
    <td align="center"><strong>iMessage</strong></td>
  </tr>
</table>

[Download IPA](https://github.com/MashiroCodfish/StickerDrawer/releases/download/v1.0/StickerDrawer-1.0-b30.ipa) | [Release notes](docs/releases/v1.0.en.md)

Sticker Drawer is an unofficial iPhone keyboard for iOS 16 and later. It uses the [Telegram API](https://core.telegram.org/api/terms) to sync your sticker packs and favorites. The app converts stickers to PNGs or animated GIFs on your device. You can use it in English or Simplified Chinese.

## Install and use

1. When sideloading the IPA, re-sign the app and its keyboard extension. Keep `PlugIns/StickerKeyboard.appex` and use the same App Group for both targets. A container that only runs the main app cannot add the keyboard to iOS.
2. Sign in with your Telegram phone number and enable the packs you want in **My Stickers**. Once the app finishes downloading and converting your stickers, you can use them offline.
3. In iOS, go to **Settings → General → Keyboard → Keyboards → Add New Keyboard**. Choose **Sticker Drawer** and turn on **Allow Full Access**. Go back to **Settings → Keyboard Setup & Test** in the app, then hold the globe key to switch to Sticker Drawer.
4. Drag a sticker into the chat. If the app doesn’t support drag and drop, hold the sticker and choose **Copy** or **Share**. Some apps display animated stickers as still images.

The main app connects directly to Telegram through TDLib and stores your session in its private directory. The keyboard uses Full Access to read and save local stickers and preferences. It never connects to the internet or reads your messages or clipboard. Clearing synced data removes your local favorites and removal history without changing your Telegram account.

## Build from source

Use an Apple silicon Mac with Xcode and the iOS 26 SDK or later. From the project root, run the following commands. The script downloads and verifies libvpx and OpenSSL, then builds them for iPhone and the arm64 simulator. [Package.resolved](TGStickerKeyboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) pins Swift package versions.

```sh
./Scripts/build-vendor.sh
cp -n Config/Local.xcconfig.example Config/Local.xcconfig
open TGStickerKeyboard.xcodeproj
```

- Set `HOST_BUNDLE_IDENTIFIER` and `DEVELOPMENT_TEAM` in `Config/Local.xcconfig`. For example, if the app uses `com.example.drawer`, the extension uses `com.example.drawer.keyboard` and both targets use `group.com.example.drawer`. Run the `StickerDrag` scheme on your iPhone.
- Get your own API ID and API hash from [my.telegram.org/apps](https://my.telegram.org/apps). Fill in `TELEGRAM_API_ID` and `TELEGRAM_API_HASH` to let users sign in with their phone number. If you leave these blank, users must enter their own app credentials on first launch. Git ignores `Config/Local.xcconfig`.
- The packaging script uses the public bundle ID in `Config/Base.xcconfig`. The first command below omits credentials. The second embeds your Telegram app credentials in the main app’s `Info.plist`. **Anyone with that IPA can extract them.** Both packages require re-signing before installation.

```sh
./Scripts/package-ipa.sh StickerDrawer.ipa
./Scripts/package-ipa.sh StickerDrawer-embedded.ipa --embed-telegram-api
```

## Source and licenses

The project source is licensed under [GPL-2.0-or-later](LICENSE). Telegram sign-in, sticker conversion, WebM parsing and keyboard navigation draw on Alan Ye’s [Shiiru](https://github.com/at-wr/shiiru/tree/185f5c69e23ca08a53b524348d8fc3bac837517c). This build includes Apache-2.0 components, so the combined program is distributed under [GPL version 3](Host/Licenses/StickerDrawer.txt). See [Apache license compatibility](https://www.apache.org/licenses/GPL-compatibility.html) and the [copyright and license notices](Host/Licenses) for individual components.

The source archive includes the app, keyboard extension, build scripts and dependency versions. The links below point to the corresponding upstream sources.

- [TDLibKit](https://github.com/Swiftgram/TDLibKit/tree/8cac7f1e120edb037cde0f287152c2a8262166a0), [TDLibFramework](https://github.com/Swiftgram/TDLibFramework/tree/efd2ea40a4b1db22042f8066f5f5a05f7355ed41), [TDLib 1.8.66 and SQLCipher](https://github.com/tdlib/td/tree/07d3a0973f5113b0827a04d54a93aaaa9e288348)
- [Lottie 4.5.2](https://github.com/airbnb/lottie-ios/tree/4.5.2), [Lottie Swift package](https://github.com/airbnb/lottie-spm/tree/04f2fd18cc9404a0a0917265a449002674f24ec9)
- [libvpx 1.17.0](https://github.com/webmproject/libvpx/tree/v1.17.0), [OpenSSL 3.5.10](https://github.com/openssl/openssl/tree/openssl-3.5.10)
