# SpoofNewDev

Per-app device identity for rooted Android. A KernelSU or Magisk module that gives **chosen apps** a different `android_id`, advertising ID, app set ID and Widevine device ID. Every other app, and the system itself, keeps seeing the real device.

The ids are set once and stay as they are until you renew them, as on a real phone.

Built and tested on a Pixel 10, Android 17, KernelSU with Zygisk Next 1.5.3. It was also verified inside a hardened app compiled ahead of time, where the usual way of replacing classes makes the runtime abort.

## Why

Security testing of apps that tie an account, or a risk decision, to the device. When a test phone has been flagged by such an app's backend, testing only goes on with a different device identity.

It was built for one such case: an app whose backend had flagged the phone. With the module, the app's data wiped and the rest of the test stack in place, the login that had been refused for two days went through. Several things changed at once, so the module's share in that is not known.

## What it changes

| Id | Where an app reads it | What the module does | Takes effect |
|---|---|---|---|
| `android_id` | `Settings.Secure` | Each app has its own value in the system's per-app settings file. The module swaps that entry's value in place. | Next reboot |
| Advertising ID | Play Services, over Binder | The service's reply carries the id as a string. The module swaps that string before the app reads the reply. | Next start of the app |
| App set ID | Play Services, over Binder | The service delivers this one through a callback. The module swaps the string as the app reads it. | Next start of the app |
| Widevine device ID | `MediaDrm.getPropertyByteArray("deviceUniqueId")` | The native method is hooked. Only that property is replaced. | Next start of the app |

### One device, many apps

The phone gets **one set of device ids** (advertising ID, app set ID, Widevine device ID). Every target reads the same three, as every app on a real phone does. Each app keeps **its own `android_id`**, which is also how Android does it.

Targeting one app or ten makes no difference to the others: an app that is not a target is never touched.

## Requirements

- KernelSU or Magisk, with Zygisk enabled.
- arm64, Android 8.0 (API 26) or newer.

Tested only on the setup above. The app set ID hook relies on names the Android framework uses since version 14; on an older system it stands aside and `log` says so.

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
sh /data/adb/modules/spoofnewdev/cli list                     # apps from the Play Store; * marks a target
sh /data/adb/modules/spoofnewdev/cli list --all               # adds the apps installed another way
sh /data/adb/modules/spoofnewdev/cli enable br.example.app    # the app becomes a target
sh /data/adb/modules/spoofnewdev/cli show                     # the device ids
sh /data/adb/modules/spoofnewdev/cli show br.example.app      # the app's android id
sh /data/adb/modules/spoofnewdev/cli renew                    # new device ids, for every target
sh /data/adb/modules/spoofnewdev/cli renew br.example.app     # new android id for the app
sh /data/adb/modules/spoofnewdev/cli disable br.example.app   # back to the real ids
sh /data/adb/modules/spoofnewdev/cli status                   # what is configured and what is on disk
```

| Command | Does |
|---|---|
| `list [--all]` | Lists the apps installed from the Play Store; `--all` adds the ones installed another way. A `*` marks a target, and each line ends with the installer: `play`, the installer's package, or `-`. |
| `enable <package>` | Makes the app a target. It gets back the `android_id` it had as a target, or a new one the first time. Creates the device ids the first time. |
| `disable <package>` | Makes the app see its real ids again. The app's `android_id` is kept, so that enabling it again is a pause and not a new identity. |
| `renew` | Draws a new set of device ids. Every target reads them at its next start. |
| `renew <package>` | Draws a new `android_id` for the app. |
| `set <id>=<value>` | Fixes a device id. |
| `set <package> android_id=<value>` | Fixes the `android_id` of an app. |
| `show` / `show <package>` | The device ids, or the `android_id` of an app. |
| `apply [package]` | Writes the `android_id` again, for one app or for all. |
| `status` | The module, the device ids, the targets and the `android_id` each one has on disk. |
| `trace <package> on\|off` | Logs the Binder traffic of an app. Verbose; meant to learn the layout of a service. |
| `log` | The module's last lines in logcat. |

Nothing changes by itself. The ids are drawn when a device or an app gets them for the first time and when `renew` is run, and at no other time. Turning an app off and on gives it the same `android_id` back.

The same is available from the module's page in the KernelSU manager: tick the apps and spoof them, give one of them a new `android_id`, stop spoofing them, or renew the ids of the whole phone. A checkbox adds the apps that did not come from the Play Store.

The `android_id` needs a reboot. The other three need only the app to start again.

## Test app

`build.sh` also builds `io.spoofnewdev.test`, which logs every id as an app reads them. Its stand-in for Play Services runs in another process and answers through real Binder calls, with fixed `original-*` values, so any other value can only have come from the module.

The test app is not installed from the Play Store, so it only shows up in `cli list --all`.

```sh
./probe.sh            # the probe's lines
./probe.sh --module   # also the module's own lines
```

The probe, for a target:

```
advertising_id=a5ca9cca-5c02-4b7c-a6e7-176eed2f734c
app_set_id=fda94eef-3a39-4b87-82dd-2585cff87487
widevine_id=71183de8fef1962a31d7503543c883a144cbe94ca9c06ad0a311c6fc155f3b15
done=yes
```

Run it as many times as you like: the three lines never change. Run `renew` and they change, once.

## Limits

These matter. Read them before relying on the module.

- **It changes four identifiers, nothing else.** A device-risk backend also reads hardware, network, location, installation history and its own records. To such a backend a new set of ids is not a new device, and it may link the new identity back.
- **The `android_id` needs an entry to swap.** The entry appears the first time the app reads its `android_id`. For an app that never did, run `apply` after its first run.
- **The advertising ID flag is left alone.** If the phone has limit ad tracking on, the app still sees it on, with the new id.
- **It does not hide root, and does not touch Play Integrity.** Use it next to the tools that do.
- **It can be noticed.** The app runs with a Zygisk module loaded, and with native methods of the framework pointing elsewhere.
- **The device ids are shared by the targets only.** Apps that are not targets keep the real ones. Two apps of the same company comparing notes would see different ids for the phone, one from each side.

## How it works

**Android id.** The value an app reads is its SSAID, stored per app in `/data/system/users/<user>/settings_ssaid.xml`. The settings provider loads that file when it starts and returns the stored value as it is. The file is Android Binary XML, but its strings are plain ASCII and each entry stores its value twice, at offsets that follow from the app id. So the tool finds the entry and rewrites 32 bytes, leaving the rest of the file untouched.

**Advertising ID and app set ID.** Both come from Play Services through Binder, and each is hooked where the framework crosses from Java into the system library, with the JNI hook of the Zygisk API. For the advertising ID, `BinderProxy`'s native transact looks at the reply of the right service and swaps the string. For the app set ID, the id arrives in a transaction that enters the app: the callback's interface is checked with `Parcel.nativeEnforceInterface`, and the first string read after that is the id, in `Parcel.nativeReadString16`.

**Widevine device ID.** `MediaDrm.getPropertyByteArray` is a native method, replaced the same way.

**Target list.** It lives under `/data/adb/spoofnewdev`, which SELinux keeps a forked zygote out of. So the module asks its root companion, through the socket the Zygisk API provides, whether the process being started belongs to a target.

Nothing is injected into the app's Java code: no dex, no change to its class loader, no worker thread.

## Layout

```
native/module.cpp       The Zygisk part: companion and the three hooks
native/zygisk.hpp       Public Zygisk API, version 4 (ISC, by John Wu)
module/                 module.prop, cli, ssaid.sh and the manager page
testapp/                The test app
build.sh                Builds the module zip and the test app into out/
```

Source files follow `.clang-format`. C++ uses four-space indents and LLVM style; Java uses four-space indents and Google's style; shell scripts use two.

## License

MIT. `native/zygisk.hpp` is the public Zygisk API header and keeps its own ISC license.
