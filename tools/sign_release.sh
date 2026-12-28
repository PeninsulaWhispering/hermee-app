#!/bin/bash
# Hermee 发布出包：hvigor(release, 已配发布签名) → 签名 .app 容器 → 校验
# 用法：KEY_PWD=... STORE_PWD=... ./tools/sign_release.sh
# 说明：hvigor 的 SignHap 只签 HAP；.app 容器自身还要 sign-app 一次，否则 AGC 报 991 非法软件包/未签名
set -e
cd "$(dirname "$0")/.."
JAVA_HOME="${JAVA_HOME:-D:/DevEco Studio/jbr}"
export JAVA_HOME
J="$JAVA_HOME/bin/java"
SIGN_TOOL="D:/DevEco Studio/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar"
CERT="./certification"
ALIAS="${KEY_ALIAS:-your_key_alias}"
# M198：版本号唯一来源 AppScope/app.json5（每次修 bug 升 versionCode/versionName 后这里自动跟着走）
VNAME=$(grep -o '"versionName": "[^"]*"' AppScope/app.json5 | sed 's/.*: "//; s/"//')
VCODE=$(grep -o '"versionCode": [0-9]*' AppScope/app.json5 | sed 's/.*: //')
VER="$VNAME-$VCODE"
NAME="Hermee-$VER"
UNAME="Hermee-$VER"
: "${KEY_PWD:?need KEY_PWD}"; : "${STORE_PWD:?need STORE_PWD}"

"D:/DevEco Studio/tools/hvigor/bin/hvigorw.bat" clean assembleHap assembleApp \
  --mode project -p product=default -p buildMode=release --no-daemon

python - <<'PY'
import zipfile
src='build/outputs/default/HermesHarmony-default-unsigned.app'
hap='entry/build/default/outputs/default/entry-default-signed.hap'
dst='dist/_pre.app'
zin=zipfile.ZipFile(src)
with zipfile.ZipFile(dst,'w',zipfile.ZIP_DEFLATED) as zout:
    for it in zin.infolist():
        data=zin.read(it.filename) if not it.is_dir() else b''
        if it.filename=='entry-default.hap': data=open(hap,'rb').read()
        zout.writestr(it,data)
PY

# 签 .app 容器（不带 -compatibleVersion / -signCode）
"$J" -jar "$SIGN_TOOL" sign-app -mode localSign -keyAlias "$ALIAS" \
  -appCertFile "$CERT/your.cer" -profileFile "$CERT/your_release.p7b" \
  -inFile "./dist/_pre.app" -signAlg SHA256withECDSA \
  -keystoreFile "$CERT/your.p12" -keystorePwd "$STORE_PWD" -keyPwd "$KEY_PWD" \
  -outFile "./dist/$NAME.app" -pwdInputMode 0
rm -f dist/_pre.app

cp "entry/build/default/outputs/default/entry-default-signed.hap" "dist/$NAME.hap"
mkdir -p dist/upload && cp "dist/$NAME.app" "dist/upload/$UNAME.app"

for f in "./dist/$NAME.hap" "./dist/$NAME.app"; do
  "$J" -jar "$SIGN_TOOL" verify-app -inFile "$f" -outCertChain "$TMPDIR/v.cer" -outProfile "$TMPDIR/v.p7b" | grep -E "Verify success|verify-app"
done
echo "DONE: dist/$NAME.app (+ upload copy)"
