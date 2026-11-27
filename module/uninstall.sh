#!/system/bin/sh
# DoppId: run by the KernelSU or Magisk manager when the module is removed.
#
# Puts back the android id recorded for every target, then removes the module's
# own data directory. If a record cannot be written back, the directory is kept
# so that nothing is lost; its path is printed, and the cli from the zip can be
# run again once the reason is fixed.

case $0 in
  */*) MODULE_DIR=${0%/*} ;;
  *) MODULE_DIR=. ;;
esac
DOPP_DIR=/data/adb/doppid

[ -d "$DOPP_DIR/targets" ] || exit 0

status=0
for target in "$DOPP_DIR"/targets/*; do
  [ -f "$target" ] || continue
  package=${target##*/}
  sh "$MODULE_DIR/cli" disable "$package" || status=1
done

if [ "$status" -eq 0 ]; then
  rm -rf "$DOPP_DIR"
  echo "DoppId: restored the android ids. Reboot to make them take effect."
else
  echo "DoppId: some android ids could not be restored. $DOPP_DIR is kept; check it with the cli from the module zip, then reboot." >&2
fi
exit "$status"
