package org.laplaceta.edu;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.PendingIntent;
import android.app.ProgressDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.pm.PackageInstaller;
import android.os.Build;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;

/**
 * Actualizaciones de la app: lee /app/version.json, descarga el APK, comprueba su huella SHA-256
 * y lo entrega al instalador de Android, que solo lo admite si lleva la misma firma.
 */
final class Actualizador {
    static final String ACCION = "org.laplaceta.edu.INSTALACION";
    static final String CANAL = "directo";
    private static final long CADA = 6 * 60 * 60 * 1000L;
    private static final int MAXIMO = 60 * 1024 * 1024;

    private final Activity app;
    private long ultima;
    private boolean ocupado;
    private AlertDialog dialogo;

    Actualizador(Activity app) { this.app = app; }

    /** manual: pedida por la persona; entonces tambien se avisa si no hay nada nuevo. */
    void comprueba(final boolean manual) {
        if (ocupado || (dialogo != null && dialogo.isShowing())) return;
        if (!manual && System.currentTimeMillis() - ultima < CADA) return;
        ocupado = true;
        new Thread(new Runnable() {
            public void run() {
                JSONObject v = null;
                try {
                    ByteArrayOutputStream b = new ByteArrayOutputStream();
                    copia(abre(MainActivity.BASE + "/app/version.json"), b, 20000);
                    v = new JSONObject(b.toString("UTF-8"));
                } catch (Exception e) {
                    v = null;
                }
                final JSONObject d = v;
                app.runOnUiThread(new Runnable() {
                    public void run() {
                        ocupado = false;
                        if (app.isFinishing()) return;
                        if (d == null) { if (manual) avisa("No se pudo comprobar si hay actualizaciones."); return; }
                        ultima = System.currentTimeMillis();
                        if (d.optInt("versionCode") > instalada()) ofrece(d);
                        else if (manual) avisa("Ya tienes la última versión.");
                    }
                });
            }
        }).start();
    }

    @SuppressWarnings("deprecation")
    private int instalada() {
        try {
            return app.getPackageManager().getPackageInfo(app.getPackageName(), 0).versionCode;
        } catch (Exception e) {
            return Integer.MAX_VALUE;
        }
    }

    private void ofrece(final JSONObject d) {
        final boolean obligatoria = instalada() < d.optInt("minimo");
        AlertDialog.Builder a = new AlertDialog.Builder(app)
                .setTitle("Actualización " + d.optString("versionName"))
                .setMessage(d.optString("notas") + (obligatoria ? "\n\nEs necesaria para seguir usando la app." : ""))
                .setCancelable(!obligatoria)
                .setPositiveButton("Actualizar", new DialogInterface.OnClickListener() {
                    public void onClick(DialogInterface x, int y) { descarga(d); }
                });
        if (!obligatoria) a.setNegativeButton("Más tarde", null);
        else a.setNegativeButton("Salir", new DialogInterface.OnClickListener() {
            public void onClick(DialogInterface x, int y) { app.finish(); }
        });
        dialogo = a.show();
    }

    @SuppressWarnings("deprecation")
    private void descarga(final JSONObject d) {
        final String url = d.optString("url"), huella = d.optString("sha256");
        if (!url.startsWith(MainActivity.BASE + "/app/") || !huella.matches("[0-9a-f]{64}")) { avisa("La actualización publicada no es válida."); return; }
        ocupado = true;
        final ProgressDialog espera = ProgressDialog.show(app, null, "Descargando la actualización…", true, false);
        new Thread(new Runnable() {
            public void run() {
                File f = new File(app.getCacheDir(), "actualizacion.apk");
                String fallo = null;
                try {
                    try (OutputStream o = new FileOutputStream(f)) { copia(abre(url), o, MAXIMO); }
                    if (!huella.equals(sha256(f))) throw new IOException("huella");
                    instala(f);
                } catch (Exception e) {
                    fallo = "No se pudo descargar o verificar la actualización.";
                }
                f.delete();
                final String m = fallo;
                app.runOnUiThread(new Runnable() {
                    public void run() {
                        ocupado = false;
                        ultima = 0;
                        if (!app.isFinishing()) espera.dismiss();
                        if (m != null) avisa(m);
                    }
                });
            }
        }).start();
    }

    private void instala(File f) throws IOException {
        PackageInstaller instalador = app.getPackageManager().getPackageInstaller();
        PackageInstaller.SessionParams p = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
        p.setAppPackageName(app.getPackageName());
        int id = instalador.createSession(p);
        try (PackageInstaller.Session s = instalador.openSession(id)) {
            try (OutputStream o = s.openWrite("base.apk", 0, f.length()); InputStream i = new FileInputStream(f)) {
                byte[] b = new byte[65536];
                for (int n; (n = i.read(b)) > 0; ) o.write(b, 0, n);
                s.fsync(o);
            }
            Intent vuelta = new Intent(app, MainActivity.class).setAction(ACCION);
            int mutable = Build.VERSION.SDK_INT >= 31 ? 0x02000000 : 0;   // PendingIntent.FLAG_MUTABLE
            s.commit(PendingIntent.getActivity(app, id, vuelta, PendingIntent.FLAG_UPDATE_CURRENT | mutable).getIntentSender());
        }
    }

    /** Respuesta del instalador de Android. */
    void resultado(Intent i) {
        int estado = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
        if (estado == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Intent confirma = i.getParcelableExtra(Intent.EXTRA_INTENT);
            if (confirma != null) app.startActivity(confirma);
        } else if (estado != PackageInstaller.STATUS_SUCCESS && estado != PackageInstaller.STATUS_FAILURE_ABORTED) {
            avisa("No se pudo instalar la actualización.");
        }
    }

    private void avisa(String texto) { Toast.makeText(app, texto, Toast.LENGTH_LONG).show(); }

    private static InputStream abre(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(10000);
        c.setReadTimeout(20000);
        c.setUseCaches(false);
        c.setInstanceFollowRedirects(false);
        if (c.getResponseCode() != 200) throw new IOException("HTTP " + c.getResponseCode());
        return c.getInputStream();
    }

    private static void copia(InputStream entra, OutputStream sale, int maximo) throws IOException {
        try (InputStream i = entra) {
            byte[] b = new byte[65536];
            int total = 0;
            for (int n; (n = i.read(b)) > 0; ) {
                total += n;
                if (total > maximo) throw new IOException("demasiado grande");
                sale.write(b, 0, n);
            }
        }
    }

    private static String sha256(File f) throws Exception {
        MessageDigest m = MessageDigest.getInstance("SHA-256");
        try (InputStream i = new FileInputStream(f)) {
            byte[] b = new byte[65536];
            for (int n; (n = i.read(b)) > 0; ) m.update(b, 0, n);
        }
        StringBuilder s = new StringBuilder();
        for (byte x : m.digest()) s.append(String.format("%02x", x & 255));
        return s.toString();
    }
}
