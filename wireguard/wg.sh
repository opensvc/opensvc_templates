#!/bin/bash
#
# OpenSVC app launcher for a WireGuard tunnel, on top of wg-quick.
#
# Reads <iface>.conf in its own directory, one only: the configuration of
# wg-quick, which names the interface.
#
# Environment, not required:
#   WG_PING           address to ping through the tunnel
#   WG_HANDSHAKE_MAX  age, in seconds, over which a handshake is stale
#
# status exit codes: 0 up, 1 down, 2 warn (interface up, remote not answering)

export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin

dir=$(dirname "$(readlink -f "$0")")
confs=("$dir"/*.conf)
if [ ${#confs[@]} -ne 1 ] || [ ! -f "${confs[0]}" ]; then
	echo "expect one <iface>.conf in $dir" >&2
	exit 3
fi
iface=$(basename "${confs[0]}" .conf)
WG_PING=${WG_PING:-}
WG_HANDSHAKE_MAX=${WG_HANDSHAKE_MAX:-180}

is_up() { [ -n "$(ip -o link show dev "$iface" type wireguard 2>/dev/null)" ]; }

# One line per peer: pubkey psk endpoint allowed-ips handshake rx tx keepalive
peers() { wg show "$iface" dump | tail -n +2; }

# The configuration, and the private key it holds, stay in the memory backed
# volume. The apparmor profiles of wg and wg-quick, enforced by ubuntu 26.04,
# only let them read /etc/wireguard: show them the volume there, in a mount
# namespace of their own.
quick() {
	unshare --mount --propagation private bash -c \
		'mount --bind "$1" /etc/wireguard && exec wg-quick "$2" "$3"' \
		quick "$dir" "$1" "$iface" 2>&1
}

human() { numfmt --to=iec-i --suffix=B "$1"; }

age() {
	local s=$1
	if ((s < 60)); then echo "${s}s"
	elif ((s < 3600)); then echo "$((s / 60))m$((s % 60))s"
	else echo "$((s / 3600))h$((s % 3600 / 60))m"
	fi
}

# True once every peer with a keepalive has done a handshake. A peer without
# keepalive only does one when there is traffic: it is not waited for.
connected() {
	local pub psk ep ips hs rx tx ka
	while read -r pub psk ep ips hs rx tx ka; do
		[ "$ka" != off ] && ((hs == 0)) && return 1
	done < <(peers)
	return 0
}

start() {
	if is_up; then
		status >/dev/null 2>&1 && {
			echo "$iface is already up"
			return 0
		}
		# The agent restarts a resource in warn. Set the tunnel up again,
		# as WireGuard resolves the name of an endpoint only once.
		echo "$iface is up with no answer from the remote: reconnect"
		stop
	fi
	command -v wg-quick >/dev/null || {
		echo "wg-quick not found: install wireguard-tools" >&2
		return 1
	}
	# wg-quick logs the commands it runs on stderr
	quick up || return 1
	for _ in {1..20}; do
		connected && return 0
		sleep 0.5
	done
	echo "$iface is up, but the remote has not answered yet" >&2
	return 0
}

stop() {
	if ! is_up; then
		echo "$iface is already down"
		return 0
	fi
	quick down && ! is_up && return 0
	# wg-quick could not do it, as when the configuration changed
	ip link delete dev "$iface"
}

status() {
	local rc=0 now pub psk ep ips hs rx tx ka line rtt
	is_up || return 1
	now=$(date +%s)
	echo "$iface $(ip -o addr show dev "$iface" scope global | awk '{printf "%s%s", s, $4; s=" "}')," \
		"udp port $(wg show "$iface" listen-port)"
	while read -r pub psk ep ips hs rx tx ka; do
		line="peer ${pub:0:8} $ep, allowed $ips"
		if ((hs == 0)); then
			line+=", no handshake"
		else
			line+=", handshake $(age $((now - hs))) ago"
		fi
		line+=", rx $(human "$rx") tx $(human "$tx")"
		if [ "$ka" != off ] && ((now - hs > WG_HANDSHAKE_MAX)); then
			echo "$line" >&2
			rc=2
		else
			echo "$line"
		fi
	done < <(peers)
	if [ -n "$WG_PING" ]; then
		if rtt=$(ping -n -c1 -W2 -I "$iface" "$WG_PING" 2>/dev/null); then
			echo "ping $WG_PING $(sed -n 's/.*time=//p' <<<"$rtt")"
		else
			echo "ping $WG_PING failed" >&2
			rc=2
		fi
	fi
	return $rc
}

# key:value lines. The agent drops the values holding a ":".
info() {
	local pub psk ep ips hs rx tx ka n=0
	echo "interface:$iface"
	is_up || return 0
	echo "public_key:$(wg show "$iface" public-key)"
	echo "listen_port:$(wg show "$iface" listen-port)"
	while read -r pub psk ep ips hs rx tx ka; do
		echo "peer${n}_public_key:$pub"
		echo "peer${n}_endpoint:${ep%:*} port ${ep##*:}"
		echo "peer${n}_allowed_ips:$ips"
		echo "peer${n}_keepalive:$ka"
		echo "peer${n}_rx_bytes:$rx"
		echo "peer${n}_tx_bytes:$tx"
		n=$((n + 1))
	done < <(peers)
	return 0
}

case "$1" in
start | stop | status | info) "$1" ;;
*) echo "usage: $0 start|stop|status|info" >&2; exit 64 ;;
esac
