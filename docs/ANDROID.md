# App Android (org.laplaceta.org)

El identificador de la app es `org.laplaceta.org` (el registrado en Play Console). Las clases Java y el esquema `org.laplaceta.edu://` de vuelta del acceso conservan ese nombre; no afectan a Play.

WebView nativo sin dependencias que muestra https://edu.laplaceta.org. Android 7 o posterior.

- Descarga: https://edu.laplaceta.org/app/actualizar.html (instalación manual; permitir «apps desconocidas»).
- El contenido se actualiza solo al publicar la web. El APK solo cambia si cambia la parte nativa.
- Acceso con Google: se abre en el navegador y vuelve a la app con un código cifrado de 2 minutos ligado a un verificador de la app (`api/_lib/auth/app.mjs`). Google no admite su acceso dentro de un WebView.
- PlacetaID se abre dentro de la app. Si su pantalla usa el acceso social de Google, Google lo rechazará ahí.

## Publicar una versión
1. Subir `VERSION_CODE` y `VERSION_NAME` en `android/version.properties` (`MIN_CODE` para obligar).
2. `ANDROID_JAR=…/android-34.jar PLACETAEDU_KEYSTORE=… PLACETAEDU_CLAVE=… SALIDA=… scripts/android.sh`: genera el APK directo, `version.json` y el AAB de Google Play.
   Si la versión va a Play, desplegar `version.json` (y sobre todo subir `MIN_CODE`) solo cuando Google la haya publicado.
3. `npm run check`, confirmar y desplegar.

La app comprueba `version.json` al abrirse (como mucho cada 6 h) y desde «Actualizar app». Verifica la huella SHA-256 y Android exige la misma firma.

## Firma
El almacén `placetaedu.jks` y su contraseña **no están en el repositorio**. Guardarlos con copia de seguridad: sin ellos no se puede actualizar la app instalada. Huella publicada en `src/.well-known/assetlinks.json`.

## Dos variantes
- Directa (`android/directo`): se actualiza sola.
- Google Play (`android/tienda`): sin `REQUEST_INSTALL_PACKAGES`; «Actualizar» abre la tienda.

La web detecta la app por el agente `PlacetaEDUApp/<versión> (<código>; <canal>)`, bloquea si el código es menor que `minimo` y avisa si es menor que `versionCode` (`src/js/app.js`). Es una ayuda a la persona usuaria, no un control de seguridad.

## Pendiente
- Probar en dispositivos reales.
- El AAB se arma sin bundletool: Play Console lo valida al subirlo.
- Con Play App Signing, añadir en `assetlinks.json` la huella del certificado de firma de Play.
- `android.jar` de compilación: API 34 (stubs de Google, desde github.com/Sable/android-platforms; no se incluye en la app).

Ficha de Play: `docs/PLAY_FICHA.md`; gráficos: `python3 scripts/play-graficos.py <salida>`.
