# App Android (org.laplaceta.edu)

WebView nativo sin dependencias que muestra https://edu.laplaceta.org. Android 7 o posterior.

- Descarga: https://edu.laplaceta.org/app/actualizar.html (instalación manual; permitir «apps desconocidas»).
- El contenido se actualiza solo al publicar la web. El APK solo cambia si cambia la parte nativa.
- Acceso con Google: se abre en el navegador y vuelve a la app con un código cifrado de 2 minutos ligado a un verificador de la app (`api/_lib/auth/app.mjs`). Google no admite su acceso dentro de un WebView.
- PlacetaID se abre dentro de la app. Si su pantalla usa el acceso social de Google, Google lo rechazará ahí.

## Publicar una versión
1. Subir `VERSION_CODE` y `VERSION_NAME` en `android/version.properties` (`MIN_CODE` para obligar).
2. `PLACETAEDU_KEYSTORE=… PLACETAEDU_CLAVE=… scripts/android.sh` (genera `src/app/PlacetaEDU.apk` y `version.json`).
3. `npm run check`, confirmar y desplegar.

La app comprueba `version.json` al abrirse (como mucho cada 6 h) y desde «Actualizar app». Verifica la huella SHA-256 y Android exige la misma firma.

## Firma
El almacén `placetaedu.jks` y su contraseña **no están en el repositorio**. Guardarlos con copia de seguridad: sin ellos no se puede actualizar la app instalada. Huella publicada en `src/.well-known/assetlinks.json`.

## Pendiente
- Probar en dispositivos reales.
- Para Google Play: formato AAB, API de destino exigida y sin `REQUEST_INSTALL_PACKAGES` (actualiza la tienda).
