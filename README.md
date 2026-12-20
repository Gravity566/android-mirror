# Android Mirror

Use your Android phone from your Mac, like iPhone Mirroring, and see your Mac on your phone too. No cable needed, only the same Wi-Fi.

**Languages:** English and Uzbek (Latin). Switch any time in both apps.

## Download

Get both apps from the [latest release](https://github.com/Gravity566/android-mirror/releases/latest):

| File | For | Needs |
|---|---|---|
| `AndroidMirror-1.0.0-mac.zip` | Mac app | Apple silicon Mac (M1 or newer), macOS 13+ |
| `android-mirror-1.0.0.apk` | Phone app | Android 8+ |

The Mac app is not signed by an Apple developer account, so on first launch **right-click it, choose Open, then click Open**. The release page has the full install steps and checksums. Intel Mac or want to change the code? Build it yourself below.

## What it does

| On your Mac | How |
|---|---|
| See and control your phone screen | scrcpy over Wi-Fi |
| Read and send texts, see the call log, call, answer and end calls | Phone app over your local network |
| See contacts and phone notifications | Phone app over your local network |
| Get calls and message alerts as Mac notifications | Long-poll from the phone app |

| On your phone | How |
|---|---|
| See your Mac screen and control it (touchpad or direct touch, pinch zoom, keyboard, shortcuts) | Mac app shares its screen only while you switch it on |

## Privacy and safety

- Everything stays on your home Wi-Fi. Nothing goes to the internet and no server is involved.
- The phone shows a new 6-digit code each time you open its app. A Mac pairs once with that code.
- Mac sharing is **off** until you switch it on, makes a fresh one-time key each time, accepts only local-network devices, and turns itself off after 30 idle minutes. A red bar shows whenever it is on.
- The connection is plain HTTP on your local network and is protected by the pairing key, not encryption. Use it on a network you trust.

## Parts

- `Sources/` and `Package.swift`: the Mac app (SwiftUI, macOS 13+).
- `AndroidCompanion/`: the Android app (Kotlin, Android 8+).
- `Resources/`, `tools/`: the logo and the script that draws it.

## Build the Mac app

Needs Xcode command line tools. For screen mirroring of the phone also install the helpers:

```bash
brew install android-platform-tools scrcpy
./build.sh
open AndroidMirror.app
```

The app is signed ad hoc. macOS asks again for **Screen Recording** and **Accessibility** each time you rebuild it. Remove the old AndroidMirror entry in Privacy & Security, add the new app and switch it on.

## Build the Android app

Needs JDK 17 and the Android command line SDK (platform 35, build-tools 35.0.0):

```bash
cd AndroidCompanion
JAVA_HOME=/path/to/jdk17 ANDROID_HOME=/path/to/android-sdk ./gradlew assembleDebug
```

The APK appears in `AndroidCompanion/app/build/outputs/apk/debug/`. Install it with `adb install -r app-debug.apk`.

## First use

1. On the phone open **Android Mirror** and tap **Start connection**. Allow messages, notifications and keep-running when asked.
2. On the Mac open **Android Mirror** and type the 6-digit code.
3. For the phone screen on the Mac: turn on Wireless debugging (or connect a cable once) and tap **Show my phone screen**.
4. For the Mac on the phone: allow Screen Recording and Accessibility, open **Mac on phone**, switch it on, then tap **Open Mac screen** on the phone.

## Known limits

- Call audio plays on the phone, not the Mac.
- Samsung phones sometimes cancel Wi-Fi debugging approval. Allow it again on the phone when it asks.
- The Mac screen viewer works on the same Wi-Fi only.
