#!/usr/bin/env bash
# Finds out which part of "Enable HDR" blacks out the panel. No root needed.
# Every phase lasts a few seconds and switches itself back to normal.
# DRY=1 runs through it without touching the display.
set -u
here=$(dirname "$(readlink -f "$0")")
log=${LOG:-/tmp/sp11-hdr-1.log}
py=$(command -v python3) || py=$(nix build --no-link --print-out-paths nixpkgs#python3)/bin/python3
[ -x "$py" ] || { echo "This needs python3."; exit 1; }
out=output.eDP-1
bl=/sys/class/backlight/dp_aux_backlight
start=$(date '+%F %T')
bl_sdr=$(cat $bl/brightness)

display() { [ -n "${DRY:-}" ] || kscreen-doctor "$@" >>"$log" 2>&1; }
backlight() { # logind lets the active session do this without root
  [ -n "${DRY:-}" ] || busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
    org.freedesktop.login1.Session SetBrightness ssu backlight dp_aux_backlight "$1" >>"$log" 2>&1
}
normal() { display $out.hdr.disable $out.wcg.disable $out.colorPowerTradeoff.preferEfficiency; }
snap() {
  {
    echo "[$(date +%T)] $1: backlight=$(cat $bl/brightness) bl_power=$(cat $bl/bl_power)"
    "$py" -I "$here/kmsdump.py" 2>&1
  } >>"$log"
}
trap 'normal; exit 1' INT TERM HUP

phase() { # name, question, settings...
  local name=$1 question=$2 answer
  shift 2
  printf '\n===== %s: %s\n' "$name" "$*" >>"$log"
  printf '\n%s starts in 3 seconds. Hands off, just watch the screen.\n' "$name"
  sleep 3
  display "$@"
  sleep 6
  snap "$name"
  if [ "$name" = "Test 1" ]; then
    backlight "$bl_sdr"
    sleep 5
    snap "$name, backlight back at $bl_sdr"
  fi
  normal
  sleep 4
  read -rp "$question " answer
  echo "ANSWER: $answer" >>"$log"
}

echo "HDR test, $start${DRY:+ (dry run)}" >"$log"
snap "SDR before"

sees="What did you see? (black / fine / anything odd)"
phase "Test 1" "Black the whole time, or did a picture show up partway?" \
  $out.hdr.enable $out.wcg.enable $out.colorPowerTradeoff.preferEfficiency
phase "Test 2" "$sees" $out.hdr.enable $out.wcg.enable $out.colorPowerTradeoff.preferAccuracy
phase "Test 3" "$sees" $out.hdr.disable $out.wcg.enable $out.colorPowerTradeoff.preferEfficiency
phase "Test 4" "$sees" $out.hdr.enable $out.wcg.disable $out.colorPowerTradeoff.preferEfficiency

snap "SDR after"
{
  printf '\n===== kernel\n'
  journalctl -k -q --no-pager -o short-precise --since "$start" | grep -iE 'msm|dpu|drm|panel|aux|SDPs'
  printf '\n===== kwin\n'
  journalctl --user -b -q --no-pager -o short-precise --since "$start" | grep -i kwin
} >>"$log" 2>&1
printf '\nDone, thanks! Results are in %s\n' "$log"
