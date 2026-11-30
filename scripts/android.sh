#!/usr/bin/env bash
# Compila y firma la app Android sin Gradle: APK de descarga directa (con actualizador) y AAB para Google Play (sin el).
# Debian/Ubuntu: apt install aapt apksigner zipalign dalvik-exchange zip openjdk-21-jdk-headless
# ANDROID_JAR: android.jar de la API 34 (la ultima que entiende este aapt2). La API de destino es TARGET.
# Uso: ANDROID_JAR=... PLACETAEDU_KEYSTORE=/ruta/firma.jks PLACETAEDU_CLAVE=/ruta/clave.txt scripts/android.sh
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
: "${PLACETAEDU_KEYSTORE:?Falta el almacen de firma (nunca en el repositorio)}"
: "${PLACETAEDU_CLAVE:?Falta el fichero con la contrasena de firma}"
: "${ANDROID_JAR:?Falta android.jar de la API 34}"
TARGET=36
v() { sed -n "s/^$1=//p" "$R/android/version.properties"; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SALIDA="${SALIDA:-$R/build-android}"; mkdir -p "$SALIDA" "$R/src/app"
aapt2 compile --dir "$R/android/res" -o "$T/res.zip"

compila() {   # canal manifiesto salida_aapt [--proto-format]
  mkdir -p "$T/$1/gen" "$T/$1/clases"
  aapt2 link ${4:-} --custom-package org.laplaceta.edu -o "$3" -I "$ANDROID_JAR" --manifest "$2" --java "$T/$1/gen" "$T/res.zip" \
    --min-sdk-version 24 --target-sdk-version "$TARGET" --version-code "$(v VERSION_CODE)" --version-name "$(v VERSION_NAME)"
  javac -nowarn -encoding UTF-8 -source 8 -target 8 -bootclasspath "$ANDROID_JAR" -d "$T/$1/clases" \
    "$T/$1/gen/org/laplaceta/edu/R.java" "$R"/android/java/org/laplaceta/edu/*.java "$R/android/$1/org/laplaceta/edu"/*.java
  dalvik-exchange --dex --min-sdk-version=24 --output="$T/$1/classes.dex" "$T/$1/clases"
}

# APK de descarga directa
compila directo "$R/android/AndroidManifest.xml" "$T/directo/base.apk"
(cd "$T/directo" && zip -q -j base.apk classes.dex)
zipalign -f -p 4 "$T/directo/base.apk" "$T/directo/alineada.apk"
APK="$R/src/app/PlacetaEDU.apk"
apksigner sign --ks "$PLACETAEDU_KEYSTORE" --ks-pass "file:$PLACETAEDU_CLAVE" --v4-signing-enabled false --out "$APK" "$T/directo/alineada.apk"
apksigner verify "$APK"

# AAB para Google Play: sin permiso de instalar paquetes
grep -v REQUEST_INSTALL_PACKAGES "$R/android/AndroidManifest.xml" > "$T/AndroidManifest.xml"
compila tienda "$T/AndroidManifest.xml" "$T/tienda/proto.apk" --proto-format
M="$T/tienda/base"; mkdir -p "$M/manifest" "$M/dex" "$T/tienda/bundle"
unzip -q "$T/tienda/proto.apk" -d "$M"
mv "$M/AndroidManifest.xml" "$M/manifest/"; cp "$T/tienda/classes.dex" "$M/dex/"
mv "$M" "$T/tienda/bundle/base"
# BundleConfig.pb: protobuf { bundletool (1) { version (2) = "1.18.3" } }
printf '\x0a\x08\x12\x061.18.3' > "$T/tienda/bundle/BundleConfig.pb"
AAB="$SALIDA/PlacetaEDU-$(v VERSION_NAME).aab"; rm -f "$AAB"
(cd "$T/tienda/bundle" && zip -q -X -D -r "$AAB" BundleConfig.pb base)
jarsigner -keystore "$PLACETAEDU_KEYSTORE" -storepass:file "$PLACETAEDU_CLAVE" -sigalg SHA256withRSA -digestalg SHA-256 "$AAB" placetaedu >/dev/null
jarsigner -verify "$AAB" >/dev/null

SUMA="$(sha256sum "$APK" | cut -d' ' -f1)"
node -e 'const [c,n,m,notas,sha,f]=process.argv.slice(1);require("fs").writeFileSync(f,JSON.stringify({versionCode:+c,versionName:n,minimo:+m,notas,url:"https://edu.laplaceta.org/app/PlacetaEDU.apk",sha256:sha},null,2)+"\n")' \
  "$(v VERSION_CODE)" "$(v VERSION_NAME)" "$(v MIN_CODE)" "$(v NOTAS)" "$SUMA" "$R/src/app/version.json"
echo "APK $APK"; echo "AAB $AAB"
