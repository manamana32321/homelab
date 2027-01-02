#!/bin/sh
set -eu

COMMIT=1673c7820ed6
KVER=4.14.98-imx
WORK=${WORK:-/var/tmp/k3s-modules}
MODULES="xt_statistic xt_limit xt_physdev xt_recent xt_NFLOG nfnetlink_log ip_set_hash_ip ip_set_hash_net"

[ "$(uname -r)" = "$KVER" ]
mkdir -p "$WORK/src"
if [ ! -f "$WORK/src/Makefile" ]; then
  [ -f "$WORK/k.tgz" ] || curl -fL "https://coral.googlesource.com/linux-imx/+archive/$COMMIT.tar.gz" -o "$WORK/k.tgz"
  tar -xzf "$WORK/k.tgz" -C "$WORK/src" --exclude=Documentation --exclude=sound
  tar -xzf "$WORK/k.tgz" -C "$WORK/src" --wildcards 'sound/*Kconfig*' 'Documentation/Kconfig*' 2>/dev/null || true
  rm -f "$WORK/k.tgz"
fi

cd "$WORK/src"
cp "/boot/config-$KVER" .config
for o in NETFILTER_XT_MATCH_STATISTIC NETFILTER_XT_MATCH_LIMIT \
  NETFILTER_XT_MATCH_PHYSDEV NETFILTER_XT_MATCH_RECENT \
  NETFILTER_XT_TARGET_NFLOG NETFILTER_NETLINK_LOG \
  IP_SET_HASH_IP IP_SET_HASH_NET; do
  ./scripts/config --module "$o"
done
make LOCALVERSION=-imx olddefconfig
diff "/boot/config-$KVER" .config > "$WORK/config.diff" || true
make LOCALVERSION=-imx -j4 modules_prepare
[ "$(cat include/config/kernel.release)" = "$KVER" ]
make LOCALVERSION=-imx -j4 M=net/netfilter modules

mkdir -p "$WORK/out"
for m in $MODULES; do
  f=$(find net/netfilter -name "$m.ko")
  cp "$f" "$WORK/out/"
done
ls -l "$WORK/out"
