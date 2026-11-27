#!/system/bin/sh
# DoppId: the small "key=value" files under /data/adb/doppid.
#
# Sourced by cli, which provides die(). The writes go through a per-process
# temporary name and a rename, so two invocations cannot interleave on one file.
#
# The shell has no local variables: every variable a function sets is global. The
# ones in this file are prefixed with _ for that reason.

# file_set <file> <key> <value>: writes one line of a file, replacing the key's line.
file_set() {
  _fs_tmp="$1.tmp.$$"
  if [ -f "$1" ]; then
    grep -v -- "^$2=" "$1" > "$_fs_tmp"
    _fs_status=$?
    [ $_fs_status -le 1 ] || {
      rm -f "$_fs_tmp"
      die "cannot read $1"
    }
  fi
  printf '%s=%s\n' "$2" "$3" >> "$_fs_tmp" || {
    rm -f "$_fs_tmp"
    die "cannot write $1"
  }
  mv "$_fs_tmp" "$1" || {
    rm -f "$_fs_tmp"
    die "cannot write $1"
  }
  chmod 600 "$1"
}

# file_get <file> <key>: the value of a key, or nothing.
file_get() {
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1
}

# file_drop <file> <key>: removes the lines of a key.
file_drop() {
  [ -f "$1" ] || return 0
  grep -q -- "^$2=" "$1"
  _fd_present=$?
  [ $_fd_present -le 1 ] || return 1
  [ $_fd_present -eq 0 ] || return 0

  _fd_tmp="$1.tmp.$$"
  grep -v -- "^$2=" "$1" > "$_fd_tmp"
  _fd_status=$?
  [ $_fd_status -le 1 ] || {
    rm -f "$_fd_tmp"
    return 1
  }
  mv "$_fd_tmp" "$1" || {
    rm -f "$_fd_tmp"
    return 1
  }
  chmod 600 "$1"
}
