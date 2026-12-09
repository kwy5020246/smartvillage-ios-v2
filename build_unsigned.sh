#!/bin/bash
set -e
cd "$(dirname "$0")"
xcodebuild -project 智慧村务管理/智慧村务管理.xcodeproj -scheme 智慧村务管理 \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath build/智慧村务管理.xcarchive \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive
rm -rf build/Payload build/智慧村务管理-未签名.ipa
mkdir -p build/Payload
cp -R "build/智慧村务管理.xcarchive/Products/Applications/智慧村务管理.app" build/Payload/
cd build && zip -qry "../智慧村务管理-未签名.ipa" Payload
echo "未签名 IPA 已生成：智慧村务管理-未签名.ipa"
