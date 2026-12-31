#!/usr/bin/env bash
# Third HDR test, for the hdr boot entry with the test driver
# (hardware.surfacePro11.hdr.testDriver = true).
# Run it as yourself: it asks for sudo once, to talk to the test driver.
# Every phase switches itself back to normal.
set -u
here=$(dirname "$(readlink -f "$0")")
log=${LOG:-/tmp/sp11-hdr-3.log}
py=$(command -v python3) || py=$(nix build --no-link --print-out-paths nixpkgs#python3)/bin/python3
[ -x "$py" ] || { echo "This needs python3."; exit 1; }
out=output.eDP-1
bl=/sys/class/backlight/dp_aux_backlight
start=$(date '+%F %T')

[ "$(id -u)" != 0 ] || { echo "Run this without sudo, it asks for it itself."; exit 1; }
sudo -v || exit 1
dir=$(sudo sh -c 'for f in /sys/kernel/debug/dri/*/eDP-1/dp_hdr_test; do [ -e "$f" ] && dirname "$f" && break; done')
if [ -z "$dir" ]; then
  echo "This boot doesn't have the test driver. Install it, reboot and pick the hdr entry first."
  exit 1
fi

display() { kscreen-doctor "$@" >>"$log" 2>&1; }
drv() { printf '%s\n' "$1" | sudo tee "$dir/dp_hdr_test" >/dev/null 2>>"$log"; }
# Panel registers: address and length in hex
regs() { drv "r $1 $2" && sudo cat "$dir/dp_hdr_test"; }
reg() { regs "$1" 1 | awk '{print $2; exit}'; } # one byte, as two hex digits
normal() {
  display $out.hdr.disable $out.wcg.disable $out.colorPowerTradeoff.preferEfficiency
  drv "vsc 0"
  drv "resend 0"
}
trap 'normal; exit 1' INT TERM HUP

snap() {
  {
    echo "[$(date +%T)] $1: backlight=$(cat $bl/brightness)"
    sudo cat "$dir/dp_color"
    echo "panel status:"
    regs 100 10; regs 170 1; regs 200 10; regs 340 20; regs 720 10; regs 2000 10
    "$py" -I "$here/kmsdump.py" 2>&1 | grep -E 'connector|metadata'
  } >>"$log" 2>&1
}
tick() { # seconds; the dots keep new frames coming
  local i
  for ((i = 0; i < $1 * 10; i++)); do printf .; sleep 0.1; done
}
ask() {
  local answer
  echo
  read -rp "$1 " answer
  echo "ANSWER: $answer" >>"$log"
}
begin() {
  printf '\n===== %s\n' "$1" >>"$log"
  printf '\n%s starts in 3 seconds. Watch the colours.\n' "$1"
  sleep 3
}

echo "HDR test 3, $start, $dir" >"$log"
echo "Put something colourful with dark areas on screen, next to this terminal, then press Enter."
read -r

{
  echo "===== panel registers in SDR"
  regs 0 100; regs 100 80; regs 300 100; regs 700 80; regs 2000 10; regs 2200 30
} >>"$log" 2>&1
snap "SDR before"

q="Black, washed out like before, or normal?"

begin "Test 1"
drv "vsc 0"; drv "resend 30"
display $out.hdr.enable $out.wcg.enable
tick 8; snap "Test 1"; normal; sleep 4
ask "$q"

begin "Test 2"
drv "vsc 1"; drv "resend 30"
display $out.hdr.enable $out.wcg.enable
tick 8; snap "Test 2"; normal; sleep 4
ask "$q"

begin "Test 3"
drv "vsc 0"; drv "resend 30"
display $out.hdr.enable $out.wcg.enable
tick 4
# Laptop panels often have their own HDR switches, at 0x340-0x35f in the
# layout Intel's driver uses. Some only show them once the graphics chip has
# identified itself at 0x300. It's all forgotten when the panel powers off.
version=$(reg 340)
echo "HDR switches before identifying: $version" >>"$log"
if [ "$version" = 00 ]; then
  drv "w 300 00"; drv "w 301 aa"; drv "w 302 01"
  tick 1
  version=$(reg 340)
fi
caps=$(reg 341)
old=$(reg 344)
{ echo "HDR switches: version $version caps $caps now $old"; regs 300 60; } >>"$log" 2>&1
switched=
if [[ $version =~ ^[0-9a-f]{2}$ && $caps =~ ^[0-9a-f]{2}$ && $old =~ ^[0-9a-f]{2}$ ]] &&
  [ "$version" != 00 ] && [ "$version" != ff ] && ((0x$caps & 1)); then
  # bit 0: decode PQ, bit 1: BT.2020, bit 7: take both from the packets instead
  new=$(printf '%x' $(((0x$old | 0x01 | (0x$caps & 0x02)) & 0x7f)))
  echo "setting 344 to $new" >>"$log"
  drv "w 344 $new"
  switched=1
fi
tick 5; snap "Test 3"
[ -z "$switched" ] || drv "w 344 $old"
normal; sleep 4
if [ -n "$switched" ]; then
  ask "Did the picture change partway? What did it look like at the end?"
else
  echo "(no HDR switches found)" >>"$log"
  ask "$q"
fi

snap "SDR after"
{
  printf '\n===== kernel\n'
  journalctl -k -q --no-pager -o short-precise --since "$start" | grep -iE 'msm|dpu|drm|panel|aux|SDPs'
} >>"$log" 2>&1
printf '\nDone, thanks! Results are in %s\n' "$log"
