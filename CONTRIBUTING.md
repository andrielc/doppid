# Contributing

Small, focused changes are welcome.

## Before sending a change

```sh
./tests/run.sh        # values, both settings-file parsers, records, backup
./build.sh --check    # the module zip and the test app, plus clang-format
```

The formatter is the one in the NDK, so the check does not depend on whichever
`clang-format` is on your `PATH`. Set `CLANG_FORMAT` to use another one.

Device testing is what proves the hooks. Install with `./install.sh`, reboot, and
run `./probe.sh --module`. The three ids must stay the same across runs, and must
change once after `renew` (or `renew <package>` for the android id).

## Style

- C++ and Java follow `.clang-format`, four-space indents, 100 columns.
- Shell follows the existing files: two-space indents, no bashisms beyond what
  Android's `mksh` has, and every function-local variable prefixed with a tag
  because the shell has no locals.
- Comments explain why, not what.
- Commit messages are imperative, scoped (`cli:`, `native:`, `README:`), and say
  what the change is for. The history is the example.

## What not to commit

`out/`, `.build/`, any `.so`, `.apk`, `.zip` or keystore. `.gitignore` covers them;
do not force-add them.

## Compatibility

The module is arm64 and API 26 or newer. The android id path handles ABX (Android
12+) and plain XML; the app set id needs Android 14's `Parcel` natives. A change
that drops one of those, or one that makes a non-target process keep the module
loaded, needs a reason in the commit message.
