#!/usr/bin/env bash
# Second HDR test: the driver that doesn't send the colour packet. No root needed.
# Every phase lasts a few seconds and switches itself back to normal.
# DRY=1 runs through it without touching the display.
set -u
here=$(dirname "$(readlink -f "$0")")
log=${LOG:-/tmp/sp11-hdr-2.log}
py=$(command -v python3) || py=$(nix build --no-link --print-out-paths nixpkgs#python3)/bin/python3
[ -x "$py" ] || { echo "This needs python3."; exit 1; }
out=output.eDP-1
bl=/sys/class/backlight/dp_aux_backlight
start=$(date '+%F %T')

if [ -z "${DRY:-}" ] && ! grep -aq "can't take a VSC SDP" "$(modinfo -n msm 2>/dev/null)" 2>/dev/null &&
  ! xz -dc "$(modinfo -n msm 2>/dev/null)" 2>/dev/null | grep -aq "can't take a VSC SDP"; then
  echo "This boot doesn't have the new HDR driver. Reboot and pick the hdr entry first."
  exit 1
fi

display() { [ -n "${DRY:-}" ] || kscreen-doctor "$@" >>"$log" 2>&1; }
normal() { display $out.hdr.disable $out.wcg.disable $out.colorPowerTradeoff.preferEfficiency; }
snap() {
  {
    echo "[$(date +%T)] $1: backlight=$(cat $bl/brightness) bl_power=$(cat $bl/bl_power)"
    "$py" -I "$here/kmsdump.py" 2>&1
  } >>"$log"
}
trap 'normal; exit 1' INT TERM HUP

phase() { # name, settings...
  local name=$1 answer
  shift
  printf '\n===== %s: %s\n' "$name" "$*" >>"$log"
  printf '\n%s starts in 3 seconds and lasts 8. Watch the colours.\n' "$name"
  sleep 3
  display "$@"
  sleep 8
  snap "$name"
  normal
  sleep 4
  read -rp "Black, or a picture? If a picture: colours normal, too strong, or washed out? " answer
  echo "ANSWER: $answer" >>"$log"
}

echo "HDR test 2, $start${DRY:+ (dry run)}" >"$log"
echo "Put something colourful on screen first (a photo, the wallpaper), then press Enter."
read -r
snap "SDR before"

phase "Test 1" $out.hdr.enable $out.wcg.enable $out.colorPowerTradeoff.preferEfficiency
phase "Test 2" $out.hdr.enable $out.wcg.enable $out.colorPowerTradeoff.preferAccuracy

snap "SDR after"
{
  printf '\n===== kernel\n'
  journalctl -k -q --no-pager -o short-precise --since "$start" | grep -iE 'msm|dpu|drm|panel|aux|SDPs'
} >>"$log" 2>&1
printf '\nDone, thanks! Results are in %s\n' "$log"
