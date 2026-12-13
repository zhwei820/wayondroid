#!/bin/bash
# Install WeChat Input Method (微信输入法, com.tencent.wetype) into a running
# rootless guest and make it the default keyboard.
#
#   scripts/install-wetype.sh [INSTANCE_ID] [LOCAL_APK]
#
# Without LOCAL_APK the APK is downloaded on the phone (the official link is the
# Android button on z.weixin.qq.com and may not be reachable from the host).
set -euo pipefail
. "$(dirname "$0")/lib/vine-instance.sh"
vine_init "${1:-}"

URL=${WETYPE_URL:-https://z.weixin.qq.com/android/download?channel=website}
WT=com.tencent.wetype
TMP=/data/local/tmp/wetype.apk
GUEST_APK=/data/local/tmp/wetype.apk
DATA=files/instances/$ID/rootless/data

booted || die "instance $ID is not booted"
wait_pm

if [ -n "${2:-}" ]; then
    echo "==> pushing $2"
    "$ADB" push "$2" $TMP >/dev/null
else
    echo "==> downloading $URL on the phone"
    sh_ "curl -fSL --retry 2 -m 600 -o $TMP '$URL'" || die "download failed"
fi
sh_ "head -c 2 $TMP | grep -q PK" || die "$TMP is not an APK"

echo "==> copying into guest $GUEST_APK"
sh_ "run-as $PKG sh -c 'mkdir -p $DATA/local/tmp && cat > $DATA/local/tmp/wetype.apk' < $TMP"
sh_ "rm -f $TMP"

echo "==> installing (pm install in the guest)"
out=$(send exec "$ID" 180000 sh -c "'pm install -r -g -S \$(stat -c %s $GUEST_APK) < $GUEST_APK; r=\$?; rm -f $GUEST_APK; exit \$r'")
echo "$out"
echo "$out" | grep -q Success || die "install failed"

# The IME service id is read back from the system rather than hard-coded: the
# service class has changed between WeType releases.
ime=""
for _ in $(seq 10); do
    ime=$(send exec "$ID" 10000 ime list -a -s | tr -d ' ' | grep "^$WT/" | head -1 || true)
    [ -n "$ime" ] && break
    sleep 1
done
[ -n "$ime" ] || die "no input method from $WT registered (ime list -a -s)"

echo "==> enabling and selecting $ime"
send exec "$ID" 10000 ime enable "$ime"
send exec "$ID" 10000 ime set "$ime"
cur=$(send exec "$ID" 10000 settings get secure default_input_method)
echo "$cur" | tr -d ' ' | grep -qxF "$ime" || die "default_input_method is '$cur', expected $ime"
echo "==> done (default keyboard: $ime)"
