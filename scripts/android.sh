#!/usr/bin/env bash
# Compila y firma la app Android sin Gradle ni dependencias externas.
# Debian/Ubuntu: apt install aapt apksigner zipalign dalvik-exchange android-sdk-platform-23 zip openjdk-21-jdk-headless
# Uso: PLACETAEDU_KEYSTORE=/ruta/firma.jks PLACETAEDU_CLAVE=/ruta/clave.txt scripts/android.sh
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
: "${PLACETAEDU_KEYSTORE:?Falta el almacen de firma (nunca en el repositorio)}"
: "${PLACETAEDU_CLAVE:?Falta el fichero con la contrasena de firma}"
JAR="${ANDROID_JAR:-/usr/lib/android-sdk/platforms/android-23/android.jar}"
v() { sed -n "s/^$1=//p" "$R/android/version.properties"; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/gen" "$T/clases" "$R/src/app"
aapt2 compile --dir "$R/android/res" -o "$T/res.zip"
aapt2 link -o "$T/base.apk" -I "$JAR" --manifest "$R/android/AndroidManifest.xml" --java "$T/gen" "$T/res.zip" \
  --min-sdk-version 24 --target-sdk-version 34 --version-code "$(v VERSION_CODE)" --version-name "$(v VERSION_NAME)"
javac -nowarn -encoding UTF-8 -source 8 -target 8 -bootclasspath "$JAR" -d "$T/clases" \
  "$T"/gen/org/laplaceta/edu/R.java "$R"/android/java/org/laplaceta/edu/*.java
dalvik-exchange --dex --min-sdk-version=24 --output="$T/classes.dex" "$T/clases"
(cd "$T" && zip -q -j base.apk classes.dex)
zipalign -f -p 4 "$T/base.apk" "$T/alineada.apk"
APK="$R/src/app/PlacetaEDU.apk"
apksigner sign --ks "$PLACETAEDU_KEYSTORE" --ks-pass "file:$PLACETAEDU_CLAVE" --v4-signing-enabled false --out "$APK" "$T/alineada.apk"
apksigner verify "$APK"
SUMA="$(sha256sum "$APK" | cut -d' ' -f1)"
node -e 'const [c,n,m,notas,sha,f]=process.argv.slice(1);require("fs").writeFileSync(f,JSON.stringify({versionCode:+c,versionName:n,minimo:+m,notas,url:"https://edu.laplaceta.org/app/PlacetaEDU.apk",sha256:sha},null,2)+"\n")' \
  "$(v VERSION_CODE)" "$(v VERSION_NAME)" "$(v MIN_CODE)" "$(v NOTAS)" "$SUMA" "$R/src/app/version.json"
echo "APK $(v VERSION_NAME) ($(v VERSION_CODE)): $APK"
