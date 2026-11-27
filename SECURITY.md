# Security

## Reporting

Please report vulnerabilities privately through this repository's GitHub Security
Advisories ("Report a vulnerability"), not in a public issue. Include the module
version, the Android version and device, the root manager and Zygisk version, and
what the module should have done.

## Scope

The module runs in two places:

- The Zygisk library, inside the processes of the apps that are targets. A bug
  there can affect the target app, up to a crash or a code path it did not expect.
- The root companion and the `cli`, which run as root. A bug there matters as much
  as any other root shell script on the device.

The WebUI page runs in the root manager's WebView and only calls the `cli`. The
test app is a diagnostic tool; it is not needed for the module to work.

## What the module touches

- `/data/system/users/<user>/settings_ssaid.xml`, in place, 16 bytes per entry.
- `/data/adb/doppid`, for the configuration and the recorded originals.
- Native methods of the framework in target processes only: `BinderProxy`,
  `Parcel` and `MediaDrm`.

It does not use the network, does not change SELinux policy, and does not inject
code into the app's Java runtime.
