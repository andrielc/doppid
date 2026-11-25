# SpoofNewDev

Per-app device identity for rooted Android. A KernelSU or Magisk module that gives **one chosen app** a different `android_id`, advertising ID, app set ID and Widevine device ID. Every other app, and the system itself, keeps seeing the real device.

Built and tested on a Pixel 10, Android 17, KernelSU with Zygisk Next 1.5.3.

## Why

Security testing of apps that tie an account, or a risk decision, to the device. When a test phone has been flagged by such an app's backend, testing only goes on with a different device identity.

## What it changes

| Id | Where an app reads it | What the module does | Takes effect |
|---|---|---|---|
| `android_id` | `Settings.Secure` | Each app has its own value in the system's per-app settings file. The module swaps that entry's value in place. | Next reboot |
| Advertising ID | `com.google.android.gms.ads.identifier.AdvertisingIdClient` and `androidx.ads.identifier.AdvertisingIdClient` | A small dex is put in front of the app's own, with shadow copies of the two client classes that return the configured value. | Next launch of the app |
| App set ID | `com.google.android.gms.appset.AppSet` | Same, for the class that hands out the app set ID client. | Next launch of the app |
| Widevine device ID | `MediaDrm.getPropertyByteArray("deviceUniqueId")` | The native method is hooked through the Zygisk API. Only that property is replaced. | Next launch of the app |

Values are generated per target and stay the same until you roll them. For any other app, the module asks once whether the process is a target and then does nothing.

## Requirements

- KernelSU or Magisk, with Zygisk enabled.
- arm64, Android 8.0 (API 26) or newer.

Magisk itself has not been tested. The module is written against version 4 of the public Zygisk API, which both support.

## Build

Needs the Android SDK (build-tools, one platform and one NDK) and a JDK. Set `ANDROID_HOME`, `ANDROID_NDK_HOME` or `JAVA_HOME` when they are not in the usual places.

```sh
./build.sh            # out/spoofnewdev-v0.1.0.zip and out/snd-test.apk
./build.sh --check    # the same, failing when a source file is not formatted
```

## Install

```sh
./install.sh          # the module through ksud, and the test app
```

Or install the zip from the KernelSU or Magisk manager. Reboot to load the module.

## Use

As root, on the device:

```sh
sh /data/adb/modules/spoofnewdev/cli list                          # user apps; * marks a target
sh /data/adb/modules/spoofnewdev/cli enable br.example.app         # new set of ids for the app
sh /data/adb/modules/spoofnewdev/cli show br.example.app           # what it will read
sh /data/adb/modules/spoofnewdev/cli roll br.example.app           # new values, all of them
sh /data/adb/modules/spoofnewdev/cli set br.example.app android_id=0123456789abcdef
sh /data/adb/modules/spoofnewdev/cli disable br.example.app        # back to the real ids
sh /data/adb/modules/spoofnewdev/cli status                        # targets, and what is on disk
```

| Command | Does |
|---|---|
| `list` | Lists the user apps. A `*` marks a target. |
| `enable <package>` | Makes the app a target and generates the four values. |
| `disable <package>` | Makes the app see its real ids again. |
| `roll <package> [id ...]` | Generates new values, for every id or for the ones listed. |
| `set <package> <id>=<value>` | Fixes the value of one id. |
| `show <package>` | Prints the values of a target. |
| `apply [package]` | Writes the android id again, for one app or for all. |
| `status` | The module, the targets and the android id each one has on disk. |
| `log` | The module's last lines in logcat. |

The same is available from the module's page in the KernelSU manager: tick the apps, then spoof, roll or stop spoofing them.

The android id needs a reboot. The other three need only the app to start again.

## Test app

`build.sh` also builds `io.spoofnewdev.test`, which logs every id as an app reads them. Its Play Services client classes are stand-ins that return fixed `original-*` values, so any other value can only have come from the shadows.

```sh
./probe.sh            # the probe's lines
./probe.sh --module   # also the module's own lines
```

A target, after a reboot:

```
android_id=0c8b80e3488f86ce
advertising_id=f1860aac-c260-44db-af75-b23dcf907af6
androidx_advertising_id=f1860aac-c260-44db-af75-b23dcf907af6
app_set_id=bb795437-2b6f-41a7-8d48-8225252a9d50 (scope 1)
widevine_id=246afd12e5b2bc363a6eb7a87333dad15cd2e11c5752e835d986970bd006d8d5
gms_shadow=yes
androidx_shadow=yes
appset_shadow=yes
done=yes
```

The same app after `disable`, without a reboot: the three in-app ids are already the originals again, and the android id follows at the next reboot.

## Limits

These matter. Read them before relying on the module.

- **It changes four identifiers, nothing else.** A device-risk backend also reads hardware, network, location, installation history and its own records. To such a backend a new set of ids is not a new device, and it may link the new identity back.
- **The shadows replace whole classes.** They keep the public methods that apps call, with the signatures of the real classes: `getAdvertisingIdInfo`, `getIsAdIdFakeForDebugLogging` and `setShouldSkipGmsCoreVersionCheck` on the Play Services client; `getAdvertisingIdInfo` and `isAdvertisingIdProviderAvailable` on the AndroidX one; `getClient` on `AppSet`. Code that reaches for any other member of those classes fails with `NoSuchMethodError`.
- **The race is won by starting early, not guaranteed.** The dex goes in front of the app's class loader as the app binds. An app that loads one of these classes before that keeps its own; `log` shows which shadows took effect.
- **The android id needs an entry to swap.** The entry appears the first time the app reads its android id. For an app that never did, run `apply` after its first run.
- **It does not hide root, and does not touch Play Integrity.** Use it next to the tools that do.
- **It can be noticed.** The app runs with a Zygisk module loaded, and with an extra dex in front of its own.

## How it works

**Android id.** The value an app reads is its SSAID, stored per app in `/data/system/users/<user>/settings_ssaid.xml`. The settings provider loads that file when it starts and returns the stored value as it is. The file is Android Binary XML, but its strings are plain ASCII and each entry stores its value twice, at offsets that follow from the app id. So the tool finds the entry and rewrites 32 bytes, leaving the rest of the file untouched.

**Advertising ID and app set ID.** For each new app process, the module reads the target's values and puts a small dex in front of the app's dex list. The dex carries `io.spoofnewdev.Bridge`, which holds the values, and the three shadow classes. A worker thread waits for the app to bind and does this before the app gets to those classes.

**Widevine device ID.** `MediaDrm.getPropertyByteArray` is a native method, so the Zygisk API's own JNI hook replaces it. The replacement calls the original and swaps the result for the `deviceUniqueId` property only.

**Target list.** It lives under `/data/adb/spoofnewdev`, which SELinux keeps a forked zygote out of. So the module asks its root companion, through the socket the Zygisk API provides, whether the process being started belongs to a target.

## Layout

```
native/module.cpp       Zygisk part: companion, native hook, dex injection
native/zygisk.hpp       Public Zygisk API, version 4 (ISC, by John Wu)
java/src/               The injected dex: the bridge and the three shadows
java/stubs/             Compile-time twins of the app's own classes; not shipped
module/                 module.prop, cli, ssaid.sh and the manager page
testapp/                The test app
build.sh                Builds the module zip and the test app into out/
```

Source files follow `.clang-format`. C++ uses four-space indents and LLVM style; Java uses four-space indents and Google's style; shell scripts use two.

## License

MIT. `native/zygisk.hpp` is the public Zygisk API header and keeps its own ISC license.
