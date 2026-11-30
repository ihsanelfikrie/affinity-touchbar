#!/bin/zsh
set -euo pipefail

# Creates a local self-signed Code Signing certificate in the user's login keychain
# so rebuilding AffinityTouchBar locally preserves Accessibility permissions across compiles.
CERT_NAME="${1:-AffinityTouchBar Local Dev}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if security find-identity -v -p codesigning | grep -q "$CERT_NAME"; then
  echo "Certificate '$CERT_NAME' already exists in keychain."
  echo "Build with: SIGN_IDENTITY=\"$CERT_NAME\" ./build.sh --run"
  exit 0
fi

echo "==> Generating local self-signed code signing certificate: $CERT_NAME"
openssl req -x509 -newkey rsa:2048 -days 3650 \
  -keyout "$TMP_DIR/dev.key" -out "$TMP_DIR/dev.crt" -nodes \
  -subj "/CN=$CERT_NAME" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=codeSigning" 2>/dev/null

openssl pkcs12 -export -legacy \
  -in "$TMP_DIR/dev.crt" -inkey "$TMP_DIR/dev.key" \
  -out "$TMP_DIR/dev.p12" -password pass:affinity 2>/dev/null

security import "$TMP_DIR/dev.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
  -P affinity -T /usr/bin/codesign

echo ""
echo "Almost done! One manual trust step required in macOS Keychain Access:"
echo "1. Open Keychain Access -> login -> Certificates -> '$CERT_NAME'"
echo "2. Double-click it -> Trust -> Code Signing -> 'Always Trust'"
echo "3. Then rebuild with: SIGN_IDENTITY=\"$CERT_NAME\" ./build.sh --run"
