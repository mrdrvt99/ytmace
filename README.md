# YTMACE

An open-source YouTube Music enhancement for iOS, from the maker of [YTKACE](https://github.com/itzzace/ytkace).

News, test builds and giveaways: [Telegram](https://t.me/ytkace)

## Features

| Area | Included |
|---|---|
| Downloads | Songs, albums and playlists without Premium, saved to a Downloads tab in your Library |
| Ad blocking | Ads between songs, feed ads and Premium prompts |
| Playback | Background play, picture in picture, audio and video switch without Premium, speed, sleep timer, seek buttons, hold to seek and a fix for streams that fail to play |
| Volume | Volume bar in the player, Volume Boost past 100%, and swipe on the artwork for volume or brightness |
| SponsorBlock | Skip the non-music parts of music videos |
| Return YouTube Dislike | Dislike counts on every song |
| Apple Watch | The YouTube Music Watch app without Premium: browse Home, your Library, playlists and downloads, and control what your phone plays |
| Interface | Light theme (or follow the system), OLED, Low Contrast, Liquid Glass, tab bar editing, hidden buttons and menu cleanup |
| Settings | YTMACE in the account menu, searchable settings, backup and restore, Experiments for YouTube Music's test features, and 17 languages |

## Compatibility

- **iOS:** 15.0 and newer (tweak packages); the prebuilt IPAs follow their YouTube Music base
- **Architecture:** arm64
- **YouTube Music:** 8.21.3 and newer
- **YTMACE:** 0.2.2

YouTube Music 9.51 requires iOS 17, so there is a separate IPA for iOS 16, and one with the Apple Watch app:

| IPA | YouTube Music base | iOS |
| --- | --- | --- |
| `YTMACE_0.2.2_YouTubeMusic_iOS16_9.39.2.ipa` | 9.39.2 | 16.0 and newer |
| `YTMACE_0.2.2_YouTubeMusic_9.51.1.ipa` | 9.51.1 | 17.0 and newer |
| `YTMACE_0.2.2_YouTubeMusic_Watch_9.51.1.ipa` | 9.51.1 with the Watch app | 17.0 and newer, watchOS 10 and newer |

Pick the 9.51.1 build unless you are on iOS 16. On iOS 15, use the tweak package with YouTube Music 8.21.3, the last version for iOS 15.

## Install

**Jailbroken.** Add the repository in Sileo, Zebra or Cydia:

```
https://itzzace.github.io/ytmace/
```

Rootless and roothide packages are both published. The repository page also has an
[Add to Sileo](https://itzzace.github.io/ytmace/) button.

**Sideloaded.** Download the IPA from the [latest release](https://github.com/itzzace/ytmace/releases/latest) and install it with TrollStore, AltStore, SideStore or LiveContainer.

**Apple Watch.** Install the Watch IPA with a sideloading app that supports Watch apps, such as BariStore. Then turn on **Apple Watch App** in YTMACE settings under Playback & Ads and restart YouTube Music. Music plays from your phone, so keep it nearby.

## Build

Fork the repository, enable Actions, open the **IPA** workflow and provide a direct link to a decrypted YouTube Music IPA you are legally allowed to use. The completed workflow provides the injected IPA as an artifact. The **Deb** workflow builds the tweak package.

## Settings

Tap your avatar in YouTube Music and choose YTMACE.

## Screenshots

<p align="center">
  <img src="screenshots/framed/settings.png" width="220" alt="YTMACE settings">
  <img src="screenshots/framed/download-menu.png" width="220" alt="Download menu">
  <img src="screenshots/framed/now-playing.png" width="220" alt="Player with seek buttons and dislikes">
</p>

<p align="center">
  <sub>Settings · Downloads · Player</sub>
</p>

<p align="center">
  <img src="screenshots/framed/library-downloads.png" width="220" alt="Downloads in the Library">
  <img src="screenshots/framed/light-home.png" width="220" alt="Home in the light theme">
  <img src="screenshots/framed/onboarding.png" width="220" alt="Welcome screen">
</p>

<p align="center">
  <sub>Library · Light theme · Quick Setup</sub>
</p>

<details>
  <summary>More screenshots</summary>
  <br>
  <p align="center">
    <img src="screenshots/framed/audio-quality.png" width="190" alt="Audio quality">
    <img src="screenshots/framed/video-quality.png" width="190" alt="Video quality">
    <img src="screenshots/framed/download-progress.png" width="190" alt="Download progress">
  </p>
  <p align="center">
    <img src="screenshots/framed/playlist-download.png" width="190" alt="Album download">
    <img src="screenshots/framed/library-playlist.png" width="190" alt="Downloaded album">
    <img src="screenshots/framed/home.png" width="190" alt="Home with the Liquid Glass tab bar">
  </p>
  <p align="center">
    <img src="screenshots/framed/player-settings.png" width="190" alt="Player settings">
    <img src="screenshots/framed/sponsorblock-settings.png" width="190" alt="SponsorBlock settings">
    <img src="screenshots/framed/glass-menu.png" width="190" alt="Liquid Glass menu">
  </p>
</details>

## Privacy

YTMACE has no activation service, analytics or telemetry. Update Alerts, when turned on, checks GitHub once a day for a new version.

## Contributing

Contributions are welcome — issues and pull requests both help.

For bug reports, include your device, iOS version and YouTube version.

For pull requests, keep each one focused on a single change and match the
surrounding style. Two things worth knowing:

- Hooks are installed by name through the helpers in `Tweak/Runtime/Hooking.h`,
  not a hooking framework, so a missing class or selector fails quietly instead
  of crashing on older YouTube versions.
- New user-facing strings go through `YTMACELocalized` and belong in
  `Resources/YTMACE.bundle/en.lproj/Localizable.strings`. Translations for the
  other 16 languages can follow separately.

Build instructions are above.

## Donate

If YTMACE is useful to you, you can support it on [Ko-fi](https://ko-fi.com/itzzace) or with crypto:

- **BTC:** `bc1q6ahl2mghgq34r3w26yhwevsza0vl8436gugxke`
- **LTC:** `LYQ2ivZ52d2zAsm896MwWEkPEi15WwprS4`

## License

YTMACE source is available under the [MIT License](LICENSE). See [Third-Party Notices](THIRD_PARTY_NOTICES.md) for components and services with separate terms.
