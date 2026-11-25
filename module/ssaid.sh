#!/system/bin/sh
# SpoofNewDev: the per-app android id.
#
# The android id an app reads is its SSAID: one value per app, kept by the system in
# /data/system/users/<user>/settings_ssaid.xml. The settings provider loads the file
# when it starts and returns the stored value as it is, without recalculating it. So
# the file is the source of truth: a new value in it is what the app reads after the
# next reboot.
#
# The file is Android Binary XML, but every string in it is plain ASCII and each
# SSAID entry stores its value twice, at offsets that follow from the app id. So a
# value is swapped in place, 16 bytes at a time, and the rest of the file is left
# byte for byte as it was. No XML tooling is involved.
#
# An entry appears when the app reads its android id for the first time. Until then
# there is nothing to swap, and `cli apply <package>` has to be run afterwards.
#
# The original values are recorded in ssaid_orig, one line per app:
#
#   <user> <app id> <package> <original value>
#
# The shell has no local variables: every variable a function sets is global. The
# ones in this file are prefixed with an underscore for that reason.

SSAID_USERS_DIR=/data/system/users

# snd_is_hex16 <text>: succeeds when the text is 16 lowercase hex characters.
snd_is_hex16() {
  case $1 in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
    *) return 1 ;;
  esac
}

# snd_bytes <file> <offset> <count>: count bytes of a file, as lowercase hex.
snd_bytes() {
  dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | od -An -v -tx1 | tr -d ' \n'
}

# snd_text <file> <offset> <count>: count ASCII bytes of a file.
snd_text() {
  dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | tr -d '\n'
}

# snd_write <file> <offset> <text>: writes the text over the bytes at the offset, in place.
snd_write() {
  printf '%s' "$3" | dd of="$1" bs=1 seek=$2 count=${#3} conv=notrunc 2>/dev/null
}

# snd_app_id <user> <package>: the numeric app id of an installed package, which is
# its uid without the user part, or nothing when it is not installed for that user.
snd_app_id() {
  _ai_uid=$(stat -c %u "/data/user/$1/$2" 2>/dev/null) || return 1
  echo $((_ai_uid % 100000))
}

# snd_entry_offsets <file> <app id>: finds the SSAID entry of an app and leaves the
# byte offsets of its two value strings in SND_VALUE_OFFSET and SND_DEFAULT_OFFSET.
# Returns 1 when the app has no entry, which is the case until it has read its
# android id once.
#
# An entry, as the serializer writes it, is a sequence of attribute values. Each one
# is a 0x2f token, two zero bytes around an attribute index, and the length of the
# string. The app id is the value of the first attribute, "name"; then come the
# value, the package name and the default value.
snd_entry_offsets() {
  _eo_file=$1
  _eo_app_id=$2
  _eo_id_length=${#_eo_app_id}

  for _eo_start in $(grep -a -b -o -F -- "$_eo_app_id" "$_eo_file" | cut -d: -f1); do
    [ "$(snd_bytes "$_eo_file" $((_eo_start - 5)) 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_start - 4)) 1)" = "00" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_start - 2)) 1)" = "00" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_start - 1)) 1)" = "$(printf '%02x' "$_eo_id_length")" ] || continue

    _eo_value=$((_eo_start + _eo_id_length))
    [ "$(snd_bytes "$_eo_file" "$_eo_value" 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_value + 3)) 2)" = "0010" ] || continue
    SND_VALUE_OFFSET=$((_eo_value + 5))
    snd_is_hex16 "$(snd_text "$_eo_file" $SND_VALUE_OFFSET 16)" || continue

    _eo_package=$((SND_VALUE_OFFSET + 16))
    [ "$(snd_bytes "$_eo_file" "$_eo_package" 2)" = "2f00" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_package + 3)) 1)" = "00" ] || continue
    _eo_package_length=$((0x$(snd_bytes "$_eo_file" $((_eo_package + 4)) 1)))

    _eo_default=$((_eo_package + 5 + _eo_package_length))
    [ "$(snd_bytes "$_eo_file" "$_eo_default" 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_eo_file" $((_eo_default + 3)) 2)" = "0010" ] || continue
    SND_DEFAULT_OFFSET=$((_eo_default + 5))
    return 0
  done
  return 1
}

# snd_record_get <user> <app id>: the recorded original value, or nothing.
snd_record_get() {
  awk -v user="$1" -v app_id="$2" '$1 == user && $2 == app_id { print $4 }' "$SND_DIR/ssaid_orig" 2>/dev/null |
    tail -n 1
}

# snd_record_put <user> <app id> <package> <value>: replaces the record of an app.
snd_record_put() {
  [ -f "$SND_DIR/ssaid_orig" ] && grep -v "^$1 $2 " "$SND_DIR/ssaid_orig" > "$SND_DIR/ssaid_orig.tmp"
  echo "$1 $2 $3 $4" >> "$SND_DIR/ssaid_orig.tmp"
  mv "$SND_DIR/ssaid_orig.tmp" "$SND_DIR/ssaid_orig"
}

# snd_record_drop <user> <app id>: removes the record of an app.
snd_record_drop() {
  [ -f "$SND_DIR/ssaid_orig" ] || return 0
  grep -v "^$1 $2 " "$SND_DIR/ssaid_orig" > "$SND_DIR/ssaid_orig.tmp"
  mv "$SND_DIR/ssaid_orig.tmp" "$SND_DIR/ssaid_orig"
}

# snd_ssaid_disk_value <user> <app id>: the android id an app has on disk, or "none".
snd_ssaid_disk_value() {
  _dv_file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  if [ -f "$_dv_file" ] && snd_entry_offsets "$_dv_file" "$2"; then
    snd_text "$_dv_file" $SND_VALUE_OFFSET 16
  else
    echo none
  fi
}

# snd_ssaid_swap <user> <app id> <value>: writes the value into the entry of an app,
# both copies of it. Returns 1 when the app has no entry.
snd_ssaid_swap() {
  _sw_file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  [ -f "$_sw_file" ] || return 1
  snd_entry_offsets "$_sw_file" "$2" || return 1
  snd_write "$_sw_file" $SND_VALUE_OFFSET "$3"
  snd_write "$_sw_file" $SND_DEFAULT_OFFSET "$3"
  [ "$(snd_text "$_sw_file" $SND_VALUE_OFFSET 16)" = "$3" ]
}

# snd_users_of <package>: the users a package is installed for.
snd_users_of() {
  for _uo_user_dir in "$SSAID_USERS_DIR"/*/; do
    _uo_user=${_uo_user_dir%/}
    _uo_user=${_uo_user##*/}
    case $_uo_user in
      '' | *[!0-9]*) continue ;;
    esac
    if [ -f "$_uo_user_dir/settings_ssaid.xml" ] && snd_app_id "$_uo_user" "$1" >/dev/null 2>&1; then
      echo "$_uo_user"
    fi
  done
}

# snd_ssaid_apply <package> <value>: writes the value into the entry of the package,
# on every user it is installed for, recording the value being replaced the first
# time. Prints one line per user.
snd_ssaid_apply() {
  _ap_package=$1
  _ap_value=$2

  for _ap_user in $(snd_users_of "$_ap_package"); do
    _ap_app_id=$(snd_app_id "$_ap_user" "$_ap_package")
    _ap_current=$(snd_ssaid_disk_value "$_ap_user" "$_ap_app_id")
    if [ "$_ap_current" = none ]; then
      echo "android_id (user $_ap_user): no entry yet. One appears the first time the app reads its android id; run 'cli apply $_ap_package' afterwards"
      continue
    fi
    if [ "$_ap_current" != "$_ap_value" ]; then
      [ -n "$(snd_record_get "$_ap_user" "$_ap_app_id")" ] ||
        snd_record_put "$_ap_user" "$_ap_app_id" "$_ap_package" "$_ap_current"
      snd_ssaid_swap "$_ap_user" "$_ap_app_id" "$_ap_value" || _ap_current=none
    fi
    echo "android_id (user $_ap_user): $_ap_current -> $_ap_value"
  done
}

# snd_ssaid_restore <package>: puts back the original values of the package and
# drops its records. Prints one line per user.
snd_ssaid_restore() {
  _rs_wanted=$1
  [ -f "$SND_DIR/ssaid_orig" ] || return 0

  while read -r _rs_user _rs_app_id _rs_package _rs_original; do
    [ "$_rs_package" = "$_rs_wanted" ] || continue
    if snd_ssaid_swap "$_rs_user" "$_rs_app_id" "$_rs_original"; then
      echo "android_id (user $_rs_user): restored $_rs_original"
    else
      echo "android_id (user $_rs_user): entry not found, nothing to restore"
    fi
    snd_record_drop "$_rs_user" "$_rs_app_id"
  done < "$SND_DIR/ssaid_orig"
}
