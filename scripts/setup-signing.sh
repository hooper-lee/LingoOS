#!/bin/bash
#
# Creates a stable self-signed code-signing certificate in the LOGIN keychain.
#
# Why: ad-hoc (`codesign -s -`) builds are identified by TCC via their cdhash, which changes on
# every rebuild — so Accessibility / Screen Recording grants silently stop working after each
# build. A self-signed certificate gives the app a *stable* signing identity, so a permission
# granted once survives every future rebuild.
#
# The certificate must live in the login keychain AND carry a codeSign trust setting, otherwise
# `codesign` refuses it ("no identity found") because it only accepts *valid* identities.
#
# Safe to re-run: no-op when the identity already exists.
#
set -euo pipefail

CN="LingoOS Local Dev"
LOGIN_KC="$HOME/Library/Keychains/login.keychain-db"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if security find-identity -v -p codesigning 2>/dev/null | grep -q "$CN"; then
  echo "✅ 证书已存在：$CN"
  security find-identity -v -p codesigning | grep "$CN"
  exit 0
fi

echo "==> 生成自签名代码签名证书：$CN"
openssl req -x509 -newkey rsa:2048 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -days 3650 -nodes -subj "/CN=$CN" \
  -addext "extendedKeyUsage=codeSigning" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" 2>/dev/null

# macOS's `security import` only understands legacy PKCS#12 (3DES + SHA1); OpenSSL 3 defaults
# to AES-256 + HMAC-SHA256 which it rejects with "MAC verification failed".
openssl pkcs12 -export -out "$WORK/cert.p12" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -passout pass:ptlocal-p12 -name "$CN"

echo "==> 导入登录钥匙串（私钥 ACL 授权给 codesign，签名时不再弹窗）"
security import "$WORK/cert.p12" -k "$LOGIN_KC" -P "ptlocal-p12" \
  -T /usr/bin/codesign -T /usr/bin/security -T /usr/bin/productsign

echo "==> 写入 codeSign 信任设置（codesign 只接受 valid 身份）"
security add-trusted-cert -p codeSign -k "$LOGIN_KC" "$WORK/cert.pem"

echo "==> 校验"
security find-identity -v -p codesigning | grep "$CN"

cat <<EOF

✅ 完成。build.sh / install.sh 会自动用这张证书签名，TCC 授权不再随构建失效。

Gatekeeper 对未公证 App 的首次双击提示仍需 右键 → 打开 豁免一次
（install.sh 已自动处理 xattr）。
EOF
