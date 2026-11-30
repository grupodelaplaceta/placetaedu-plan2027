package org.laplaceta.edu;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.widget.Toast;

/**
 * Version de Google Play: la app nunca se actualiza sola. La web avisa de que hay una version nueva
 * y «Actualizar» abre la ficha de la tienda.
 */
final class Actualizador {
    static final String ACCION = "org.laplaceta.edu.INSTALACION";
    static final String CANAL = "tienda";

    private final Activity app;

    Actualizador(Activity app) { this.app = app; }

    void comprueba(boolean manual) {
        if (!manual) return;
        try {
            app.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + app.getPackageName())));
        } catch (ActivityNotFoundException e) {
            Toast.makeText(app, "Abre Google Play para actualizar la app.", Toast.LENGTH_LONG).show();
        }
    }

    void resultado(Intent i) { }
}
