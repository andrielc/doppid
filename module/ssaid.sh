#!/system/bin/sh
# DoppId: the per-app android id.
#
# The android id an app reads is its SSAID: one value per app, kept by the system in
# /data/system/users/<user>/settings_ssaid.xml. The settings provider loads the file
# when it starts and returns the stored value as it is, without recalculating it. So
# the file is the source of truth: a new value in it is what the app reads after the
# next reboot.
#
# Two shapes of that file exist:
#
#   ABX  Android 12 and newer writes an Android binary XML, with "ABX\0" as its
#        first four bytes. An SSAID entry is a sequence of attributes. Each one is
#        a 0x2f token, a two-byte attribute index, a type byte and a length byte,
#        followed by the string. The app id is the value of "name"; then come the
#        value, the package name and the default value.
#
#   XML  Older releases, and builds with the binary format turned off, write plain
#        text: <setting ... name="<app id>" value="..." package="..."
#        defaultValue="..." />.
#
# A value is swapped in place, 16 bytes at a time, and the rest of the file is left
# byte for byte as it was: the inode, its owner, its permissions and its SELinux
# label stay as they are. No XML tooling is involved. Before the first write to a
# user's file, a copy of it is kept under $DOPP_DIR/backup.
#
# An entry appears when the app reads its android id for the first time. Until then
# there is nothing to swap, and `cli apply <package>` has to be run afterwards.
#
# The original values are recorded in ssaid_orig, one line per app:
#
#   <user> <app id> <package> <original value>
#
# The shell has no local variables: every variable a function sets is global. The
# ones in this file are prefixed with _ for that reason. This file is sourced with
# values.sh; dopp_is_hex16 uses the hex check from it.

SSAID_USERS_DIR=/data/system/users

# dopp_is_hex16 <text>: succeeds when the text is 16 lowercase hex characters.
# The characters are listed rather than given as a range: in some locales a range
# such as a-f also matches A-F.
dopp_is_hex16() {
  [ ${#1} -eq 16 ] && dopp_is_hex "$1"
}

# dopp_bytes <file> <offset> <count>: count bytes of a file, as lowercase hex.
dopp_bytes() {
  dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | od -An -v -tx1 | tr -d ' \n'
}

# dopp_text <file> <offset> <count>: count ASCII bytes of a file.
dopp_text() {
  dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | tr -d '\n'
}

# dopp_write <file> <offset> <text>: writes the text over the bytes at the offset, in place.
dopp_write() {
  printf '%s' "$3" | dd of="$1" bs=1 seek=$2 count=${#3} conv=notrunc 2>/dev/null
}

# dopp_ssaid_format <file>: "abx", "xml", or nothing when the file is neither.
dopp_ssaid_format() {
  [ -f "$1" ] || return 1
  _sf_magic=$(dopp_bytes "$1" 0 4)
  case $_sf_magic in
    41425800) echo abx ;;
    3c* | efbbbf3c*) echo xml ;;
  esac
}

# dopp_app_id <user> <package>: the numeric app id of an installed package, which is
# its uid without the user part, or nothing when it is not installed for that user.
dopp_app_id() {
  _ai_uid=$(stat -c %u "/data/user/$1/$2" 2>/dev/null) || return 1
  echo $((_ai_uid % 100000))
}

# dopp_abx_offsets <file> <app id>: finds the SSAID entry of an app in an ABX file and
# leaves the byte offsets of its two value strings in DOPP_VALUE_OFFSET and
# DOPP_DEFAULT_OFFSET. Returns 1 when the app has no entry.
dopp_abx_offsets() {
  _eo_file=$1
  _eo_app_id=$2
  _eo_id_length=${#_eo_app_id}

  for _eo_start in $(grep -a -b -o -F -- "$_eo_app_id" "$_eo_file" | cut -d: -f1); do
    [ "$(dopp_bytes "$_eo_file" $((_eo_start - 5)) 1)" = "2f" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_start - 4)) 1)" = "00" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_start - 2)) 1)" = "00" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_start - 1)) 1)" = "$(printf '%02x' "$_eo_id_length")" ] || continue

    _eo_value=$((_eo_start + _eo_id_length))
    [ "$(dopp_bytes "$_eo_file" "$_eo_value" 1)" = "2f" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_value + 3)) 2)" = "0010" ] || continue
    DOPP_VALUE_OFFSET=$((_eo_value + 5))
    dopp_is_hex16 "$(dopp_text "$_eo_file" $DOPP_VALUE_OFFSET 16)" || continue

    _eo_package=$((DOPP_VALUE_OFFSET + 16))
    [ "$(dopp_bytes "$_eo_file" "$_eo_package" 2)" = "2f00" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_package + 3)) 1)" = "00" ] || continue
    _eo_package_length=$((0x$(dopp_bytes "$_eo_file" $((_eo_package + 4)) 1)))

    _eo_default=$((_eo_package + 5 + _eo_package_length))
    [ "$(dopp_bytes "$_eo_file" "$_eo_default" 1)" = "2f" ] || continue
    [ "$(dopp_bytes "$_eo_file" $((_eo_default + 3)) 2)" = "0010" ] || continue
    DOPP_DEFAULT_OFFSET=$((_eo_default + 5))
    return 0
  done
  return 1
}

# dopp_xml_offsets <file> <app id>: the same, for a plain-text settings file.
dopp_xml_offsets() {
  _xo_file=$1
  _xo_app_id=$2

  _xo_line=$(grep -a -n "name=\"$_xo_app_id\"" "$_xo_file" | head -n 1 | cut -d: -f1)
  [ -n "$_xo_line" ] || return 1
  _xo_text=$(sed -n "${_xo_line}p" "$_xo_file")

  _xo_value_at=$(printf '%s\n' "$_xo_text" | grep -b -o 'value="' | head -n 1 | cut -d: -f1)
  _xo_default_at=$(printf '%s\n' "$_xo_text" | grep -b -o 'defaultValue="' | head -n 1 | cut -d: -f1)
  [ -n "$_xo_value_at" ] && [ -n "$_xo_default_at" ] || return 1

  _xo_line_start=0
  [ "$_xo_line" -gt 1 ] && _xo_line_start=$(head -n $((_xo_line - 1)) "$_xo_file" | wc -c)
  DOPP_VALUE_OFFSET=$((_xo_line_start + _xo_value_at + 7))
  DOPP_DEFAULT_OFFSET=$((_xo_line_start + _xo_default_at + 14))

  dopp_is_hex16 "$(dopp_text "$_xo_file" $DOPP_VALUE_OFFSET 16)" || return 1
  dopp_is_hex16 "$(dopp_text "$_xo_file" $DOPP_DEFAULT_OFFSET 16)" || return 1
  return 0
}

# dopp_entry_offsets <file> <app id>: finds the entry in either shape of the file.
dopp_entry_offsets() {
  case $(dopp_ssaid_format "$1") in
    abx) dopp_abx_offsets "$@" ;;
    xml) dopp_xml_offsets "$@" ;;
    *) return 1 ;;
  esac
}

# dopp_ssaid_backup <user>: keeps a copy of the user's settings file from before the
# first write, under $DOPP_DIR/backup. It is a last resort: the per-app originals in
# ssaid_orig are what restore uses.
dopp_ssaid_backup() {
  _bk_file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  _bk_copy="$DOPP_DIR/backup/$1-settings_ssaid.xml"
  [ -f "$_bk_file" ] || return 0
  [ -f "$_bk_copy" ] && return 0
  mkdir -p "$DOPP_DIR/backup" || return 1
  chmod 700 "$DOPP_DIR/backup"
  cp -p "$_bk_file" "$_bk_copy" 2>/dev/null || cp "$_bk_file" "$_bk_copy" || return 1
  chmod 600 "$_bk_copy"
}

# dopp_record_get <user> <app id>: the recorded original value, or nothing.
dopp_record_get() {
  awk -v user="$1" -v app_id="$2" '$1 == user && $2 == app_id { print $4 }' "$DOPP_DIR/ssaid_orig" 2>/dev/null |
    tail -n 1
}

# dopp_record_put <user> <app id> <package> <value>: replaces the record of an app.
dopp_record_put() {
  _rp_tmp="$DOPP_DIR/ssaid_orig.$$"
  if [ -f "$DOPP_DIR/ssaid_orig" ]; then
    grep -v -- "^$1 $2 " "$DOPP_DIR/ssaid_orig" > "$_rp_tmp" || {
      [ $? -eq 1 ] || { rm -f "$_rp_tmp"; return 1; }
    }
  fi
  printf '%s %s %s %s\n' "$1" "$2" "$3" "$4" >> "$_rp_tmp" || {
    rm -f "$_rp_tmp"
    return 1
  }
  mv "$_rp_tmp" "$DOPP_DIR/ssaid_orig" || {
    rm -f "$_rp_tmp"
    return 1
  }
  chmod 600 "$DOPP_DIR/ssaid_orig"
}

# dopp_record_drop <user> <app id>: removes the record of an app.
dopp_record_drop() {
  [ -f "$DOPP_DIR/ssaid_orig" ] || return 0
  _rd_tmp="$DOPP_DIR/ssaid_orig.$$"
  grep -v -- "^$1 $2 " "$DOPP_DIR/ssaid_orig" > "$_rd_tmp" || {
    [ $? -eq 1 ] || { rm -f "$_rd_tmp"; return 1; }
  }
  mv "$_rd_tmp" "$DOPP_DIR/ssaid_orig" || {
    rm -f "$_rd_tmp"
    return 1
  }
  chmod 600 "$DOPP_DIR/ssaid_orig"
}

# dopp_ssaid_disk_value <user> <app id>: the android id an app has on disk, or "none".
dopp_ssaid_disk_value() {
  _dv_file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  if [ -f "$_dv_file" ] && dopp_entry_offsets "$_dv_file" "$2"; then
    dopp_text "$_dv_file" $DOPP_VALUE_OFFSET 16
  else
    echo none
  fi
}

# dopp_ssaid_swap <user> <app id> <value>: writes the value into the entry of an app,
# both copies of it. Returns 1 when the app has no entry or the write did not stick.
dopp_ssaid_swap() {
  _sw_file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  [ -f "$_sw_file" ] || return 1
  dopp_entry_offsets "$_sw_file" "$2" || return 1
  dopp_ssaid_backup "$1"
  dopp_write "$_sw_file" $DOPP_VALUE_OFFSET "$3"
  dopp_write "$_sw_file" $DOPP_DEFAULT_OFFSET "$3"
  sync 2>/dev/null || true
  [ "$(dopp_text "$_sw_file" $DOPP_VALUE_OFFSET 16)" = "$3" ] &&
    [ "$(dopp_text "$_sw_file" $DOPP_DEFAULT_OFFSET 16)" = "$3" ]
}

# dopp_users_of <package>: the users a package is installed for.
dopp_users_of() {
  for _uo_user_dir in "$SSAID_USERS_DIR"/*/; do
    _uo_user=${_uo_user_dir%/}
    _uo_user=${_uo_user##*/}
    case $_uo_user in
      '' | *[!0-9]*) continue ;;
    esac
    if [ -f "$_uo_user_dir/settings_ssaid.xml" ] && dopp_app_id "$_uo_user" "$1" >/dev/null 2>&1; then
      echo "$_uo_user"
    fi
  done
}

# dopp_ssaid_apply <package> <value>: writes the value into the entry of the package,
# on every user it is installed for, recording the value being replaced the first
# time. Prints one line per user.
dopp_ssaid_apply() {
  _ap_package=$1
  _ap_value=$2

  for _ap_user in $(dopp_users_of "$_ap_package"); do
    _ap_app_id=$(dopp_app_id "$_ap_user" "$_ap_package") || continue
    _ap_file="$SSAID_USERS_DIR/$_ap_user/settings_ssaid.xml"
    _ap_current=$(dopp_ssaid_disk_value "$_ap_user" "$_ap_app_id")
    if [ "$_ap_current" = none ]; then
      case $(dopp_ssaid_format "$_ap_file") in
        abx | xml)
          echo "android_id (user $_ap_user): no entry yet. One appears the first time the app reads its android id; run 'cli apply $_ap_package' afterwards"
          ;;
        *)
          echo "android_id (user $_ap_user): the settings file has an unknown format; the android id is not written"
          ;;
      esac
      continue
    fi
    if [ "$_ap_current" = "$_ap_value" ] &&
      [ "$(dopp_text "$_ap_file" $DOPP_DEFAULT_OFFSET 16)" = "$_ap_value" ]; then
      echo "android_id (user $_ap_user): already $_ap_value"
      continue
    fi
    if [ -z "$(dopp_record_get "$_ap_user" "$_ap_app_id")" ]; then
      dopp_record_put "$_ap_user" "$_ap_app_id" "$_ap_package" "$_ap_current" || {
        echo "android_id (user $_ap_user): could not record the original value; nothing written"
        continue
      }
    fi
    if dopp_ssaid_swap "$_ap_user" "$_ap_app_id" "$_ap_value"; then
      echo "android_id (user $_ap_user): $_ap_current -> $_ap_value"
    else
      echo "android_id (user $_ap_user): could not write the entry; it may have changed while the app was running"
    fi
  done
}

# dopp_ssaid_restore <package>: puts back the original values of the package and
# drops its records. Prints one line per user.
dopp_ssaid_restore() {
  _rs_wanted=$1
  [ -f "$DOPP_DIR/ssaid_orig" ] || return 0

  while read -r _rs_user _rs_app_id _rs_package _rs_original; do
    [ "$_rs_package" = "$_rs_wanted" ] || continue
    if dopp_ssaid_swap "$_rs_user" "$_rs_app_id" "$_rs_original"; then
      echo "android_id (user $_rs_user): restored $_rs_original"
      dopp_record_drop "$_rs_user" "$_rs_app_id"
    else
      echo "android_id (user $_rs_user): entry not found, nothing to restore"
    fi
  done < "$DOPP_DIR/ssaid_orig"
}
