#!/bin/sh
# Exercise the deployed Monit commands with local fixtures only.
set -eu
cd "$(dirname "$0")/.."
conf=opnsense/vpnvn.monit.in
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LOG="$tmp/log"
cat > "$tmp/curl" <<'EOF'
#!/bin/sh
echo "$*" >> "$LOG"
case "$*" in
  *"--interface if!ovpnc1"*)
    case "$SCENARIO:$*" in
      first:*api.ipify.org) printf 115.75.13.5 ;;
      second:*cloudflare.com*) echo ip=115.75.13.5 ;;
      wrong:*) echo 115.75.13.50 ;;
      *) exit 28 ;;
    esac ;;
  *"--interface"*) exit 99 ;;
  *) test "$SCENARIO" != offline ;;
esac
EOF
chmod +x "$tmp/curl"
probe=$(sed -n "1s/^.*-c '\(.*\)'\" timeout.*/\1/p" "$conf" | sed "s|PATH=|PATH=$tmp:|")
start=$(sed -n "2s/^.*-c '\(.*\)'\" with timeout.*/\1/p" "$conf" | sed "s|/var/run/|$tmp/|;s|/usr/local/sbin/configctl|echo|")
test -n "$probe" && test -n "$start" || exit 1
check() {
  : > "$LOG"
  rc=0
  SCENARIO=$1 sh -c "$probe" || rc=$?
  test "$rc" = "$2"
  test "$(wc -l < "$LOG")" -eq "$3"
}
check first 0 1
check second 0 2
check wrong 1 3
check failed 1 3
check offline 2 4
test "$(sh -c "$start")" = 'openvpn restart @INSTANCE_UUID@'
test -z "$(sh -c "$start")"
touch -t 202001010000 "$tmp/vpnvn-restart"
test "$(sh -c "$start")" = 'openvpn restart @INSTANCE_UUID@'
echo "VPN probe and cooldown checks passed"
