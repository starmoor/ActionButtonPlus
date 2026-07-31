#!/bin/zsh
# ActionButtonPlus 真机诊断与控制脚本：
#   bash diag.sh                # 触发并打印 SpringBoard 内存运行快照 + Darwin 状态位
#   bash diag.sh --logs         # 拉取 actionbuttonplus_sb.log
#   bash diag.sh --debug on|off # 远程开关 debugLog 并触发热重载
set -e

SSH="${PHONE_SSH:-$HOME/MyProjects/iOS/tools/phone-ssh.py}"

case "$1" in
  --debug)
    VAL="${2:-on}"
    if [[ "$VAL" == "on" || "$VAL" == "1" ]]; then BOOL_VAL="true"; else BOOL_VAL="false"; fi
    python3 "$SSH" execl "
PLIST=/var/mobile/Library/Preferences/com.starmoor.actionbuttonplus.plist
[ -f \"\$PLIST\" ] || plutil -create binary1 \"\$PLIST\"
plutil -replace debugLog -bool $BOOL_VAL \"\$PLIST\"
NOTIFY=\$(command -v notifyctl || command -v notifyutil || true)
[ -n \"\$NOTIFY\" ] && \"\$NOTIFY\" -p com.starmoor.actionbuttonplus.prefschanged
echo 'debugLog set to $BOOL_VAL and reloaded.'
"
    exit 0
    ;;
  --logs)
    printf '=== [ActionButtonPlus] file log ===\n'
    python3 "$SSH" execl '
FOUND=0
for p in /var/mobile/Library/Caches/actionbuttonplus_sb.log /tmp/actionbuttonplus_sb.log; do
  if [ -f "$p" ]; then
    echo "--- $p ---"
    tail -n 80 "$p"
    FOUND=1
  fi
done
[ "$FOUND" -eq 1 ] || echo "(no log file yet; enable with --debug on)"
'
    exit 0
    ;;
esac

printf '=== 1. Darwin State Bitmask ===\n'
python3 "$SSH" execl '
NOTIFY=$(command -v notifyctl || command -v notifyutil || true)
if [ -n "$NOTIFY" ]; then
  "$NOTIFY" -p com.starmoor.actionbuttonplus.statusreq 2>/dev/null || true
  sleep 0.2
  "$NOTIFY" -g com.starmoor.actionbuttonplus.state 2>/dev/null || echo "(unavailable)"
else
  echo "(missing notifyctl/notifyutil on device)"
fi
'

printf '\n=== 2. SpringBoard Runtime Snapshot ===\n'
python3 "$SSH" execl '
NOTIFY=$(command -v notifyctl || command -v notifyutil || true)
if [ -z "$NOTIFY" ]; then
  echo "(missing notifyctl/notifyutil on device)"
  exit 0
fi
rm -f /tmp/actionbuttonplus_diag.json /private/tmp/actionbuttonplus_diag.json 2>/dev/null || true
"$NOTIFY" -p com.starmoor.actionbuttonplus.diag 2>/dev/null || true
sleep 0.4
FOUND=0
for p in /tmp/actionbuttonplus_diag.json /private/tmp/actionbuttonplus_diag.json; do
  if [ -f "$p" ]; then
    echo "--- $p ---"
    cat "$p"
    FOUND=1
    break
  fi
done
if [ "$FOUND" -eq 0 ]; then
  echo "(no snapshot written: SpringBoard may not have ActionButtonPlus.dylib injected)"
fi
'
