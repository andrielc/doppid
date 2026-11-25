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
  _uid=$(stat -c %u "/data/user/$1/$2" 2>/dev/null) || return 1
  echo $((_uid % 100000))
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
  _file=$1
  _app_id=$2
  _id_length=${#_app_id}

  for _start in $(grep -a -b -o -F -- "$_app_id" "$_file" | cut -d: -f1); do
    [ "$(snd_bytes "$_file" $((_start - 5)) 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_file" $((_start - 4)) 1)" = "00" ] || continue
    [ "$(snd_bytes "$_file" $((_start - 2)) 1)" = "00" ] || continue
    [ "$(snd_bytes "$_file" $((_start - 1)) 1)" = "$(printf '%02x' "$_id_length")" ] || continue

    _value=$((_start + _id_length))
    [ "$(snd_bytes "$_file" "$_value" 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_file" $((_value + 3)) 2)" = "0010" ] || continue
    SND_VALUE_OFFSET=$((_value + 5))
    snd_is_hex16 "$(snd_text "$_file" $SND_VALUE_OFFSET 16)" || continue

    _package=$((SND_VALUE_OFFSET + 16))
    [ "$(snd_bytes "$_file" "$_package" 2)" = "2f00" ] || continue
    [ "$(snd_bytes "$_file" $((_package + 3)) 1)" = "00" ] || continue
    _package_length=$((0x$(snd_bytes "$_file" $((_package + 4)) 1)))

    _default=$((_package + 5 + _package_length))
    [ "$(snd_bytes "$_file" "$_default" 1)" = "2f" ] || continue
    [ "$(snd_bytes "$_file" $((_default + 3)) 2)" = "0010" ] || continue
    SND_DEFAULT_OFFSET=$((_default + 5))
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
  _file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  if [ -f "$_file" ] && snd_entry_offsets "$_file" "$2"; then
    snd_text "$_file" $SND_VALUE_OFFSET 16
  else
    echo none
  fi
}

# snd_ssaid_swap <user> <app id> <value>: writes the value into the entry of an app,
# both copies of it. Returns 1 when the app has no entry.
snd_ssaid_swap() {
  _file="$SSAID_USERS_DIR/$1/settings_ssaid.xml"
  [ -f "$_file" ] || return 1
  snd_entry_offsets "$_file" "$2" || return 1
  snd_write "$_file" $SND_VALUE_OFFSET "$3"
  snd_write "$_file" $SND_DEFAULT_OFFSET "$3"
  [ "$(snd_text "$_file" $SND_VALUE_OFFSET 16)" = "$3" ]
}

# snd_users_of <package>: the users a package is installed for.
snd_users_of() {
  for _user_dir in "$SSAID_USERS_DIR"/*/; do
    _user=${_user_dir%/}
    _user=${_user##*/}
    case $_user in
      '' | *[!0-9]*) continue ;;
    esac
    if [ -f "$_user_dir/settings_ssaid.xml" ] && snd_app_id "$_user" "$1" >/dev/null 2>&1; then
      echo "$_user"
    fi
  done
}

# snd_ssaid_apply <package> <value>: writes the value into the entry of the package,
# on every user it is installed for, recording the value being replaced the first
# time. Prints one line per user.
snd_ssaid_apply() {
  _package=$1
  _value=$2

  for _user in $(snd_users_of "$_package"); do
    _app_id=$(snd_app_id "$_user" "$_package")
    _current=$(snd_ssaid_disk_value "$_user" "$_app_id")
    if [ "$_current" = none ]; then
      echo "android_id (user $_user): no entry yet. One appears the first time the app reads its android id; run 'cli apply $_package' afterwards"
      continue
    fi
    if [ "$_current" != "$_value" ]; then
      [ -n "$(snd_record_get "$_user" "$_app_id")" ] ||
        snd_record_put "$_user" "$_app_id" "$_package" "$_current"
      snd_ssaid_swap "$_user" "$_app_id" "$_value" || _current=none
    fi
    echo "android_id (user $_user): $_current -> $_value"
  done
}

# snd_ssaid_restore <package>: puts back the original values of the package and
# drops its records. Prints one line per user.
snd_ssaid_restore() {
  _wanted=$1
  [ -f "$SND_DIR/ssaid_orig" ] || return 0

  while read -r _user _app_id _package _original; do
    [ "$_package" = "$_wanted" ] || continue
    if snd_ssaid_swap "$_user" "$_app_id" "$_original"; then
      echo "android_id (user $_user): restored $_original"
    else
      echo "android_id (user $_user): entry not found, nothing to restore"
    fi
    snd_record_drop "$_user" "$_app_id"
  done < "$SND_DIR/ssaid_orig"
}
