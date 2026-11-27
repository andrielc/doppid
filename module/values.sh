#!/system/bin/sh
# DoppId: the shape of the four ids, and drawing new ones.
#
# Sourced by cli. Nothing here touches the file system, so tests can source this
# file on its own (tests/run.sh does).
#
# The shell has no local variables: every variable a function sets is global. The
# ones in this file are prefixed with _ so a callee does not overwrite its caller's.

# dopp_is_hex <text>: succeeds when the text is lowercase hex and not empty.
dopp_is_hex() {
  case $1 in
    '' | *[!0123456789abcdef]*) return 1 ;;
  esac
}

# dopp_is_uuid <text>: succeeds when the text is a lowercase UUID.
dopp_is_uuid() {
  [ ${#1} -eq 36 ] || return 1
  [ "${1:8:1}" = - ] || return 1
  [ "${1:13:1}" = - ] || return 1
  [ "${1:18:1}" = - ] || return 1
  [ "${1:23:1}" = - ] || return 1
  dopp_is_hex "$(printf '%s' "$1" | tr -d '-')"
}

# dopp_random_hex <bytes>: that many random bytes, as lowercase hex.
dopp_random_hex() {
  od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'
}

# dopp_random_uuid: a version 4, variant 1 UUID, the shape of the real ids.
dopp_random_uuid() {
  _ru_hex=$(dopp_random_hex 16)
  _ru_variant=$(( (0x${_ru_hex:16:1} & 0x3) | 0x8 ))
  echo "${_ru_hex:0:8}-${_ru_hex:8:4}-4${_ru_hex:13:3}-$(printf '%x' "$_ru_variant")${_ru_hex:17:3}-${_ru_hex:20:12}"
}

# dopp_generate <id>: a fresh valid value for one of the device ids.
dopp_generate() {
  case $1 in
    android_id) dopp_random_hex 8 ;;
    advertising_id | app_set_id) dopp_random_uuid ;;
    widevine_id) dopp_random_hex 32 ;;
    *) return 1 ;;
  esac
}
