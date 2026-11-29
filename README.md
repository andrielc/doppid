<div align="center">

# 🎭 DoppId

<img src="docs/banner.svg" width="100%" alt="DoppId — per-app device identity for rooted Android" />

**Per-app device identity for rooted Android**

*`android_id` · advertising ID · app set ID · Widevine — for the apps you pick, and for nothing else.*

<img src="docs/demo.gif" width="92%" alt="DoppId on a Pixel 10: an app is enabled, the phone reboots, and the same app reads a different android_id, advertising ID, app set ID and Widevine ID" />

<sub>One app on a Pixel 10, before and after. `io.doppid.test` is the bundled test app;
its stand-in Play Services returns the fixed originals `1111…` and `2222…`.</sub>

[![Android](https://img.shields.io/badge/Android-8.0%2B-brightgreen?style=for-the-badge&logo=android&logoColor=white)](https://developer.android.com)
[![Zygisk](https://img.shields.io/badge/Zygisk-API%204-blueviolet?style=for-the-badge)](https://github.com/topjohnwu/Magisk)
[![KernelSU](https://img.shields.io/badge/KernelSU-Supported-blue?style=for-the-badge)](https://kernelsu.org)
[![Magisk](https://img.shields.io/badge/Magisk-Supported-orange?style=for-the-badge)](https://github.com/topjohnwu/Magisk)
[![License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](LICENSE)
[![Build](https://img.shields.io/github/actions/workflow/status/andrielc/doppid/build.yml?style=for-the-badge&label=build)](https://github.com/andrielc/doppid/actions/workflows/build.yml)

[**⬇️ Download**](../../releases) &nbsp;•&nbsp; [**⚡ Install**](#install) &nbsp;•&nbsp; [**⚠️ Limits**](#limits)

</div>

---

## 📋 Overview

**DoppId** is a KernelSU or Magisk module that gives **chosen apps** a different
`android_id`, advertising ID, app set ID and Widevine device ID. Every other app, and
the system itself, keeps seeing the real device.

The ids are set once and stay as they are until you renew them, as on a real phone.

> [!NOTE]
> Tested on a Pixel 10, Android 17, KernelSU + Zygisk Next 1.5.3. It was also
> verified inside a hardened app compiled ahead of time, where the usual way of
> replacing classes makes the runtime abort.

### 👥 Who it is for

- Security testers whose test phone has been flagged by an app's backend.
- Developers testing device-bound flows without a second phone.
- Anyone who needs a **per-app** identity, not a global spoof.

## 🎯 Why

Security testing of apps that tie an account, or a risk decision, to the device. When
a test phone has been flagged by such an app's backend, testing only goes on with a
different device identity.

The module was built for one such case, and shared in case another test phone needs
the same. The tool is narrow on purpose: four identifiers, nothing else.

<details>
<summary>The case it was built for</summary>

It was built for an app whose backend had flagged the phone. With the module, the
app's data wiped and the rest of the test stack in place, the login that had been
refused for two days went through. Several things changed at once, so the module's
share in that is not known.

</details>

---

## 🧩 What it changes

| Id | Where an app reads it | What the module does | Takes effect |
|---|---|---|---|
| `android_id` | `Settings.Secure` | Each app has its own value in the system's per-app settings file. The module swaps that entry's value in place. | Next reboot |
| Advertising ID | Play Services, over Binder | The service's reply carries the id as a string. The module swaps that string before the app reads the reply. | Next start of the app |
| App set ID | Play Services, over Binder | The service delivers this one through a callback. The module swaps the string as the app reads it. | Next start of the app |
| Widevine device ID | `MediaDrm.getPropertyByteArray("deviceUniqueId")` | The native method is hooked. Only that property is replaced. | Next start of the app |

> [!NOTE]
> **One set of device ids, one `android_id` per app.** The phone gets one set of
> device ids (advertising ID, app set ID, Widevine device ID). Every target reads
> the same three, as every app on a real phone does. Each app keeps **its own
> `android_id`**, which is also how Android does it.

Targeting one app or ten makes no difference to the others: an app that is not a
target is never touched.

## ✅ Requirements

- KernelSU or Magisk, with Zygisk enabled: the Zygisk Next of KernelSU, or the
  Zygisk of Magisk.
- arm64, Android 8.0 (API 26) or newer.

| Id | Needs |
|---|---|
| `android_id` | Android 8+; ABX settings files on 12+, plain XML before |
| Advertising ID | Android 8+ |
| App set ID | Android 14+; on an older system the module stands aside and `log` says so |
| Widevine device ID | Android 8+ |

The matrix is what the code can do; the setup above is the one it was tested on.

> [!IMPORTANT]
> The `android_id` is written into the settings file and takes effect after a
> reboot. Enabling an app, disabling it, or renewing its id needs one.

<a id="install"></a>

## ⚡ Install

### 📦 From a release

Download the latest `doppid-vX.Y.Z.zip` from [Releases](../../releases), install
it from the KernelSU or Magisk manager, and reboot.

### 🛠️ From source

```sh
./build.sh            # out/doppid-vX.Y.Z.zip and out/doppid-test.apk
./install.sh          # the module through ksud or magisk, and the test app
```

### 🚀 First run

As root, on the device:

```sh
cd /data/adb/modules/doppid
sh cli list                     # * marks a target
sh cli enable br.example.app
sh cli show
```

Reboot for the `android_id`. The other three apply the next time the app starts.

From source, `./probe.sh --module` shows what the target app reads, and the module's
own log lines.

## 🚀 Use

`cli` is the whole tool:

```sh
cd /data/adb/modules/doppid
sh cli list                     # apps from the Play Store; * marks a target
sh cli list --all               # adds the apps installed another way
sh cli enable br.example.app    # the app becomes a target
sh cli show                     # the device ids
sh cli show br.example.app      # the app's android id
sh cli renew                    # new device ids, for every target
sh cli renew br.example.app     # new android id for the app
sh cli disable br.example.app   # back to the real ids
sh cli status                   # what is configured and what is on disk
```

| Command | Does |
|---|---|
| `list [--all]` | Lists the apps installed from the Play Store; `--all` adds the ones installed another way. A `*` marks a target, and each line ends with the installer: `play`, the installer's package, or `-`. |
| `enable <package>` | Makes the app a target. It gets back the `android_id` it had as a target, or a new one the first time. Creates the device ids the first time. |
| `disable <package>` | Makes the app see its real ids again. The app's `android_id` is kept, so enabling it again is a pause and not a new identity. |
| `renew` | Draws a new set of device ids. Every target reads them at its next start. |
| `renew <package>` | Draws a new `android_id` for the app. |
| `set <id>=<value>` | Fixes a device id: `advertising_id`, `app_set_id`, `widevine_id`. |
| `set <package> android_id=<value>` | Fixes the `android_id` of an app. |
| `show` / `show <package>` | The device ids, or the `android_id` of an app. |
| `apply [package]` | Writes the `android_id` again, for one app or for all. |
| `status` | The module, the device ids, the targets and the `android_id` each one has on disk. |
| `trace <package> on\|off` | Logs the Binder traffic of an app. Verbose; meant to learn the layout of a service. |
| `log [lines]` | The module's last lines in logcat. |

Nothing changes by itself. The ids are drawn when a device or an app gets them for
the first time and when `renew` is run, and at no other time. Turning an app off and
on gives it the same `android_id` back.

### 🖥️ Manager

The same is available from the module's page in the KernelSU manager: tick the apps
and spoof them, give one of them a new `android_id`, stop spoofing them, or renew the
ids of the whole phone. A checkbox adds the apps that did not come from the Play
Store. The manager's Action button (KernelSU and Magisk) prints `cli status`.

The `android_id` needs a reboot. The other three need only the app to start again.

## 🧹 Uninstall

Remove the module in the manager. Its `uninstall.sh` puts back the `android_id`
recorded for every target, drops the records, and removes `/data/adb/doppid`;
reboot afterwards. If a value cannot be written back, the directory is kept and its
path is printed, so nothing is lost.

`cli disable <package>` restores one app without removing the module.

## 🧪 Test app

`build.sh` also builds `io.doppid.test`, which logs every id as an app reads
them. Its stand-in for Play Services runs in another process and answers through
real Binder calls, with fixed `original-*` values, so any other value can only have
come from the module.

The test app is not installed from the Play Store, so it only shows up in
`cli list --all`.

```sh
./probe.sh            # the probe's lines
./probe.sh --module   # also the module's own lines
```

The probe clears the log buffer first, so a line from an earlier run cannot be taken
for this one.

For a target:

```text
advertising_id=a5ca9cca-5c02-4b7c-a6e7-176eed2f734c
app_set_id=fda94eef-3a39-4b87-82dd-2585cff87487
widevine_id=71183de8fef1962a31d7503543c883a144cbe94ca9c06ad0a311c6fc155f3b15
done=yes
```

Run it as many times as you like: the three lines never change. Run `renew` and they
change, once.

`./tests/run.sh` covers the parts that do not need a device: the value formats, both
settings-file parsers, the record file and the backup.

<a id="limits"></a>

## ⚠️ Limits

> [!WARNING]
> Read these before relying on the module. It changes four identifiers; it does not
> make the phone a new device to a determined backend.

- **It changes four identifiers, nothing else.** A device-risk backend also reads hardware, network, location, installation history and its own records. To such a backend a new set of ids is not a new device, and it may link the new identity back.
- **The `android_id` needs an entry to swap.** The entry appears the first time the app reads its `android_id`. For an app that never did, run `apply` after its first run.
- **Write the `android_id` and reboot before changing settings.** The value is written into the file, not into the running settings provider. A write by the provider before the reboot (an app install, for instance) can put the old value back.
- **The advertising ID flag is left alone.** If the phone has limit ad tracking on, the app still sees it on, with the new id.
- **The Widevine id can break playback.** Apps that bind provisioning or playback to `deviceUniqueId` may refuse to play protected content after a renew.
- **The trace logs what the app reads.** `trace` prints the first bytes of Binder replies to logcat; they can contain identifiers. Turn it off when the layout is known.
- **It does not hide root, and does not touch Play Integrity.** Use it next to the tools that do.
- **It can be noticed.** The app runs with a Zygisk module loaded, and with native methods of the framework pointing elsewhere.
- **The device ids are shared by the targets only.** Apps that are not targets keep the real ones. Two apps of the same company comparing notes would see different ids for the phone, one from each side.
- **There is a way back.** `disable` restores the recorded `android_id`; `uninstall.sh` does it for every target; a copy of each settings file from before the first write is kept under `/data/adb/doppid/backup`.

## 🔬 How it works

At app start Zygisk asks the root companion whether the process belongs to a
target. A process that does not is left alone, and the module is unloaded from it.
The four ids are handled this way:

**Android id.** The value an app reads is its SSAID, stored per app in
`/data/system/users/<user>/settings_ssaid.xml`. The settings provider loads that file
when it starts and returns the stored value as it is. Android 12 and newer write the
file as ABX, a compact binary XML; the SSAID strings in it are plain ASCII, and an
entry stores its value twice, at offsets that follow from the app id. Older releases
write plain XML, with `value` and `defaultValue` attributes. The tool finds the entry
in either shape and rewrites the 16-byte value in both places, leaving the rest of
the file, its inode, its owner and its label untouched.

**Advertising ID and app set ID.** Both come from Play Services through Binder, and
each is hooked where the framework crosses from Java into the system library, with
the JNI hook of the Zygisk API. For the advertising ID, `BinderProxy`'s native
transact looks at the reply of the right service and swaps the string. For the app
set ID, the id arrives in a transaction that enters the app: the callback's interface
is checked with `Parcel.nativeEnforceInterface`, and the id is the string read next,
in `Parcel.nativeReadString16`. The presence int before it is watched too, so a
callback that carries no id does not leave the hook armed for the next string on that
thread.

**Widevine device ID.** `MediaDrm.getPropertyByteArray` is a native method, replaced
the same way.

**Target list.** It lives under `/data/adb/doppid`, which SELinux keeps a forked
zygote out of. So the module asks its root companion, through the socket the Zygisk
API provides, whether the process being started belongs to a target.

Nothing is injected into the app's Java code: no dex, no change to its class loader,
no worker thread.

## 📁 Layout

| Path | What it is |
|---|---|
| `native/module.cpp` | The Zygisk part: the companion and the three hooks |
| `native/zygisk.hpp` | The public Zygisk API, version 4 (ISC, by John Wu) |
| `module/` | `module.prop`, `cli`, `values.sh`, `files.sh`, `ssaid.sh`, `action.sh`, `uninstall.sh` |
| `module/webroot/` | The manager page |
| `testapp/` | The test app, and its stand-ins for Play Services |
| `tests/` | Off-device unit tests |
| `docs/` | The banner, the demo GIF and the social card |
| `.github/` | CI and release workflows, issue templates |
| `build.sh` | Builds the module zip and the test app into `out/` |
| `install.sh` | Installs the build on the connected device |
| `probe.sh` | Runs the test app's probe and prints what it logged |

C++ and Java follow `.clang-format`: four-space indents, 100 columns, LLVM for C++
and Google for Java. Shell scripts use two.

## 🛠️ Development

| Command | Does |
|---|---|
| `./build.sh` | Builds everything into `out/` |
| `./build.sh --check` | The same, failing when a source file is not formatted |
| `./tests/run.sh` | Value formats, both settings-file parsers, records, backup |
| `./install.sh` | Installs the module and the test app on the connected device |
| `./probe.sh --module` | The probe's lines, and the module's |

`--check` uses the `clang-format` from the NDK, so the check does not depend on
whichever version is on the `PATH`. The module zip is built with fixed timestamps,
so two builds of the same tree are the same file.

CI runs the tests and the build on every push and pull request, and a tag builds a
release with the update metadata for the managers.

<details>
<summary><strong>❓ FAQ</strong></summary>

**Does it hide root or pass Play Integrity?**
No. It changes four identifiers. Use it next to the tools that hide root; it does not
touch Play Integrity.

**Which apps does it change?**
Only the packages you enable. Every other app, and the system, keeps the real ids.

**Do I need to reboot?**
Yes for `android_id`. The advertising ID, app set ID and Widevine id apply the next
time the app starts.

**Does `disable` give the app a new identity?**
No. It restores the recorded original; `renew <package>` is what draws a new
`android_id`.

**Why does `apply` say "no entry yet"?**
The app has not read its `android_id` yet, so the system has no entry to change.
Start the app once, then run `cli apply <package>`.

**Does it work on Android 8?**
The module does. `android_id` handles plain XML before 12 and ABX on 12+; the app set
id needs 14+. See [Requirements](#requirements).

**Is it detectable?**
Yes. The app runs with a Zygisk module loaded and with framework methods pointing
elsewhere; see [Limits](#limits).

**What happens on uninstall?**
`uninstall.sh` restores the recorded `android_id` for every target and removes the
module's data directory. Reboot afterwards.

</details>

<details>
<summary><strong>🙏 Credits &amp; Acknowledgements</strong></summary>

- [John Wu](https://github.com/topjohnwu) for the Zygisk API header, `native/zygisk.hpp` (ISC).
- KernelSU, Magisk and Zygisk Next for the runtimes.
- The Play Services interfaces that the test app's stand-ins follow.
- Everyone who tests on a device and sends the probe output back.

</details>

## 🤝 Contributing

Small, focused changes with a device run in the description are the easiest to take.
See [`CONTRIBUTING.md`](CONTRIBUTING.md).

## 🔒 Security

Report vulnerabilities privately through the repository's GitHub Security
Advisories, not in a public issue. [`SECURITY.md`](SECURITY.md) has the scope and
what the module touches.

<div align="center">

### 🌟 Support this project

<a href="../../stargazers">⭐ <strong>Star this repo</strong></a> &nbsp;•&nbsp;
<a href="../../issues">🐛 <strong>Report issues</strong></a> &nbsp;•&nbsp;
<a href="../../fork">🍴 <strong>Fork it</strong></a>

</div>

## ⚖️ Disclaimer

This is a root module that changes identifiers on a device. It is provided as-is,
with no warranty; use it on devices you own or are authorized to test. It is not
affiliated with Google, KernelSU or Magisk.

## 📄 License

MIT, copyright 2026 0x88. `native/zygisk.hpp` keeps its own ISC license.
