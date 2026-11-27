#!/system/bin/sh
# DoppId: the Action button of the KernelSU or Magisk manager runs this.
# It prints the state of the module; the cli next to it has the other commands.

case $0 in
  */*) MODULE_DIR=${0%/*} ;;
  *) MODULE_DIR=. ;;
esac

exec sh "$MODULE_DIR/cli" status
