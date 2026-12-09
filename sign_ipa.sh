#!/bin/bash
# 用法：./sign_ipa.sh "iPhone Distribution: 你的证书名" /path/to/profile.mobileprovision unsigned.ipa signed.ipa
set -e
CERT="$1"; PROFILE="$2"; IN="$3"; OUT="$4"
TMP=$(mktemp -d)
unzip -q "$IN" -d "$TMP"
APP=$(find "$TMP/Payload" -maxdepth 1 -name "*.app" -type d | head -1)
cp "$PROFILE" "$APP/embedded.mobileprovision"
codesign -f -s "$CERT" --entitlements "$(dirname "$0")/Entitlements.plist" "$APP"
rm -f "$OUT"
cd "$TMP" && zip -qry "$OUT" Payload
echo "已签名 IPA：$OUT"
