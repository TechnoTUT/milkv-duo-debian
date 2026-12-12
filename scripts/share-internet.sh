#!/bin/bash
# Host side: shares this computer's internet connection with a Duo on USB.
# Runtime settings only (nothing permanent); "off" or a reboot undoes them.
#
#   sudo ./scripts/share-internet.sh on    enable NAT, set the Duo's default route
#   sudo ./scripts/share-internet.sh off   undo
#
# Needs firewalld. The Duo is reached as root at 192.168.42.1; set DUO_SSH
# options (e.g. DUO_SSH="-i key") if you do not use the password.
set -euo pipefail

PREFIX=${USB_NET_PREFIX:-192.168.42}
DUO=${PREFIX}.1

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
command -v firewall-cmd >/dev/null || { echo "firewalld is required" >&2; exit 1; }

UPLINK=$(ip -4 route show default | awk '{print $5; exit}')
USBIF=$(ip -4 -o addr show | awk -v p="$PREFIX." 'index($4,p)==1 {print $2; exit}')
HOSTIP=$(ip -4 -o addr show dev "$USBIF" | awk '{sub("/.*","",$4); print $4; exit}')
[ -n "$UPLINK" ] && [ -n "$USBIF" ] || { echo "uplink or Duo interface not found" >&2; exit 1; }
ZONE=$(firewall-cmd --get-zone-of-interface="$UPLINK")

duo() { ssh ${DUO_SSH:-} -o ConnectTimeout=8 "root@$DUO" "$@"; }

case "${1:-}" in
  on)
    echo "uplink=$UPLINK ($ZONE)  duo-if=$USBIF  host-ip=$HOSTIP"
    sysctl -w net.ipv4.ip_forward=1 >/dev/null
    firewall-cmd --zone="$ZONE" --change-interface="$USBIF" >/dev/null
    firewall-cmd --zone="$ZONE" --add-masquerade >/dev/null
    firewall-cmd --zone="$ZONE" --add-forward >/dev/null
    duo "ip route replace default via $HOSTIP dev usb0 metric 50"
    echo "done: the Duo should now reach the internet"
    ;;
  off)
    duo "ip route del default dev usb0" 2>/dev/null || true
    firewall-cmd --reload >/dev/null
    sysctl -w net.ipv4.ip_forward=0 >/dev/null
    echo "done"
    ;;
  *) echo "usage: $0 on|off" >&2; exit 1 ;;
esac
