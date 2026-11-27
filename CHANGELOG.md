# Changelog

## 0.1.0

First release.

- Per-app `android_id`: the SSAID entry is swapped in place in the settings file,
  for both ABX (Android 12 and newer) and plain XML (older) files, and takes effect
  after a reboot.
- Advertising ID and app set ID: the Play Services ids are swapped at the Binder
  boundary, in the service's reply and in the callback's string. Both need only the
  app to start again.
- Widevine device ID: `MediaDrm.getPropertyByteArray("deviceUniqueId")` is replaced.
- One set of device ids for the phone, one `android_id` per target, as on a real
  device. The ids change only on `renew`.
- Command line tool, KernelSU WebUI page, a Magisk/KernelSU Action button, and a
  Magisk/KernelSU uninstall that restores the recorded android ids.
- The module's library is unloaded from processes that are not targets.
- A copy of each settings file is kept under `/data/adb/doppid/backup` before
  the first write, and the original values are recorded per app.
- Test app with stand-in Play Services in another process, and off-device unit
  tests for the value formats, both settings-file parsers and the record file.
