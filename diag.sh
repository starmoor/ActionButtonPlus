#!/bin/zsh
# ActionButtonPlus 真机诊断与控制脚本：
#   bash diag.sh                # 触发并打印 SpringBoard 内存运行快照 + plist 摘要
#   bash diag.sh --logs         # 拉取 actionbuttonplus_sb.log 与最近 os_log
#   bash diag.sh --debug on|off # 远程开关 debugLog 并触发热重载
set -e

SSH="${PHONE_SSH:-$HOME/MyProjects/iOS/tools/phone-ssh.py}"

case "$1" in
  --debug)
    VAL="${2:-on}"
    if [[ "$VAL" == "on" || "$VAL" == "1" ]]; then BOOL_VAL="true"; else BOOL_VAL="false"; fi
    python3 "$SSH" execl "
defaults write com.starmoor.actionbuttonplus debugLog -bool $BOOL_VAL
notifyutil -p com.starmoor.actionbuttonplus.prefschanged
echo 'debugLog set to $BOOL_VAL and reloaded.'
"
    exit 0
    ;;
  --logs)
    echo "=== [ActionButtonPlus] file log ==="
    python3 "$SSH" execl '
for p in /var/jb/var/mobile/Library/Caches/actionbuttonplus_sb.log /var/mobile/Library/Caches/actionbuttonplus_sb.log /var/containers/Bundle/Application/.jbroot-*/var/mobile/Library/Caches/actionbuttonplus_sb.log; do
  if [ -f "$p" ]; then
    echo "--- $p ---"
    tail -n 80 "$p"
  fi
done
'
    echo "\n=== [ActionButtonPlus] recent os_log (5m) ==="
    python3 "$SSH" execl "log show --last 5m --predicate 'subsystem == \"com.starmoor.actionbuttonplus\"' --style compact 2>/dev/null | tail -n 60"
    exit 0
    ;;
esac

echo "=== 1. Darwin State Bitmask ==="
python3 "$SSH" execl '
notifyutil -p com.starmoor.actionbuttonplus.statusreq 2>/dev/null || true
sleep 0.2
notifyutil -g com.starmoor.actionbuttonplus.state 2>/dev/null || echo "(unavailable)"
'

echo "\n=== 2. SpringBoard Runtime Snapshot ==="
python3 "$SSH" execl '
for p in /tmp/actionbuttonplus_diag.json /var/jb/tmp/actionbuttonplus_diag.json /var/containers/Bundle/Application/.jbroot-*/tmp/actionbuttonplus_diag.json; do
  rm -f "$p" 2>/dev/null || true
done
notifyutil -p com.starmoor.actionbuttonplus.diag 2>/dev/null || true
sleep 0.4
FOUND=0
for p in /var/containers/Bundle/Application/.jbroot-*/tmp/actionbuttonplus_diag.json /var/jb/tmp/actionbuttonplus_diag.json /tmp/actionbuttonplus_diag.json; do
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
