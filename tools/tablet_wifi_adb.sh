#!/bin/sh
# Put the tablet's adb on Wi-Fi port 5555 and connect to it.
# Android forgets this at every reboot (keeping it needs root), so after a
# reboot plug the tablet in by USB once and run this again.
ADB=${ADB:-/opt/homebrew/share/android-commandlinetools/platform-tools/adb}
SERIAL=R52Y60520RZ
PORT=5555
if $ADB -s "$SERIAL" get-state >/dev/null 2>&1; then
  IP=$($ADB -s "$SERIAL" shell ip -f inet addr show wlan0 | sed -n 's/.*inet \([0-9.]*\).*/\1/p')
  $ADB -s "$SERIAL" tcpip $PORT && sleep 3
else
  IP=${1:-192.168.8.128}  # not on USB: try the last known address (or pass one)
fi
$ADB connect "$IP:$PORT"
$ADB devices
