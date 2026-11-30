package org.laplaceta.edu;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.DownloadManager;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Message;
import android.os.SystemClock;
import android.util.Base64;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.webkit.CookieManager;
import android.webkit.DownloadListener;
import android.webkit.URLUtil;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import java.security.MessageDigest;
import java.security.SecureRandom;

/** PlacetaEDU: el campus de edu.laplaceta.org como aplicacion. */
public class MainActivity extends Activity {
    static final String BASE = "https://edu.laplaceta.org";
    private static final String SITIO = "edu.laplaceta.org";
    private static final String INICIO = BASE + "/campus.html";
    private static final int ARCHIVO = 1;
    private static final int B64 = Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP;

    private FrameLayout raiz;
    private WebView web, emergente;
    private View ventana, splash, sinRed;
    private ProgressBar barra;
    private ValueCallback<Uri[]> eligiendo;
    private Actualizador actualizador;
    private String pendiente = INICIO;
    private boolean fallo, enNavegador;
    private long arranque;

    @Override
    protected void onCreate(Bundle estado) {
        super.onCreate(estado);
        arranque = SystemClock.uptimeMillis();
        actualizador = new Actualizador(this);
        raiz = new FrameLayout(this);
        web = nuevaWeb();
        raiz.addView(web, lleno());
        barra = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        barra.setMax(100);
        barra.setVisibility(View.GONE);
        raiz.addView(barra, new FrameLayout.LayoutParams(-1, px(4), Gravity.TOP));
        sinRed = pantallaSinRed();
        sinRed.setVisibility(View.GONE);
        raiz.addView(sinRed, lleno());
        splash = pantallaInicio();
        raiz.addView(splash, lleno());
        // Android 15+ dibuja bajo las barras del sistema: se reserva su espacio (y el del teclado) con el color de la marca.
        raiz.setBackgroundColor(getResources().getColor(R.color.marca));
        if (Build.VERSION.SDK_INT >= 30) {
            raiz.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
                public WindowInsets onApplyWindowInsets(View v, WindowInsets w) {
                    Insets i = w.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                    v.setPadding(i.left, i.top, i.right, i.bottom);
                    return WindowInsets.CONSUMED;
                }
            });
        }
        setContentView(raiz);

        String destino = enlace(getIntent());
        if (destino == null && estado != null && web.restoreState(estado) != null) return;
        web.loadUrl(destino != null ? destino : INICIO);
    }

    /** Direccion que pide el intent: un enlace del campus o la vuelta del acceso con Google. */
    private String enlace(Intent i) {
        Uri u = i == null ? null : i.getData();
        if (u == null || !Intent.ACTION_VIEW.equals(i.getAction())) return null;
        if ("https".equals(u.getScheme()) && SITIO.equals(u.getHost())) return u.toString();
        if ("org.laplaceta.edu".equals(u.getScheme()) && "auth".equals(u.getHost())) {
            String codigo = u.getQueryParameter("code");
            SharedPreferences p = getSharedPreferences("acceso", MODE_PRIVATE);
            String verificador = p.getString("verificador", null);
            // Sin un acceso iniciado por esta app, el enlace se ignora.
            if (codigo == null || verificador == null || !codigo.matches("[A-Za-z0-9_-]{20,1200}")) return null;
            p.edit().remove("verificador").apply();
            enNavegador = false;
            return BASE + "/api/auth/callback?canje=" + codigo + "&verificador=" + verificador;
        }
        return null;
    }

    @Override
    protected void onNewIntent(Intent i) {
        super.onNewIntent(i);
        if (Actualizador.ACCION.equals(i.getAction())) { actualizador.resultado(i); return; }
        String destino = enlace(i);
        if (destino != null) { cierraEmergente(); web.loadUrl(destino); }
    }

    /** Google no admite el acceso dentro de una app: se hace en el navegador y vuelve con un codigo de un solo uso. */
    private void accesoGoogle(Uri original) {
        try {
            byte[] azar = new byte[48];
            new SecureRandom().nextBytes(azar);
            String verificador = Base64.encodeToString(azar, B64);
            String reto = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(verificador.getBytes("US-ASCII")), B64);
            getSharedPreferences("acceso", MODE_PRIVATE).edit().putString("verificador", verificador).apply();
            Uri.Builder u = Uri.parse(BASE + "/api/auth/google").buildUpon().appendQueryParameter("app", reto);
            String curso = original.getQueryParameter("curso");
            if (curso != null) u.appendQueryParameter("curso", curso);
            enNavegador = true;
            fuera(u.build());
        } catch (Exception e) {
            Toast.makeText(this, "No se pudo abrir el acceso.", Toast.LENGTH_LONG).show();
        }
    }

    /** Abre en una pestana del navegador. */
    private void fuera(Uri u) {
        Intent i = new Intent(Intent.ACTION_VIEW, u);
        if ("https".equals(u.getScheme())) {
            Bundle pestana = new Bundle();
            pestana.putBinder("android.support.customtabs.extra.SESSION", null);
            i.putExtras(pestana);
            i.putExtra("android.support.customtabs.extra.TOOLBAR_COLOR", getResources().getColor(R.color.marca));
        }
        try {
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "No hay ninguna app para abrir este enlace.", Toast.LENGTH_LONG).show();
        }
    }

    /** Paginas que se muestran dentro de la app: el campus y los servicios de acceso y de cuentas. */
    private static boolean dentro(Uri u) {
        String h = u.getHost();
        return "https".equals(u.getScheme()) && h != null && (h.equals("laplaceta.org") || h.endsWith(".laplaceta.org")
                || h.equals("placetaid-web-plan2027.vercel.app") || h.equals("placetaone.vercel.app") || h.endsWith(".supabase.co"));
    }

    private boolean navega(Uri u) {
        if (SITIO.equals(u.getHost())) {
            String ruta = u.getPath();
            if ("/app/actualizar.html".equals(ruta)) { actualizador.comprueba(true); return true; }
            if ("/api/auth/google".equals(ruta)) { cierraEmergente(); accesoGoogle(u); return true; }
        }
        if (dentro(u)) return false;
        String e = u.getScheme();
        if ("https".equals(e) || "http".equals(e) || "mailto".equals(e) || "tel".equals(e)) fuera(u);
        return true;
    }

    @SuppressLint("SetJavaScriptEnabled")
    private WebView nuevaWeb() {
        final WebView w = new WebView(this);
        w.setBackgroundColor(getResources().getColor(R.color.fondo));
        WebSettings s = w.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setSupportMultipleWindows(true);
        s.setJavaScriptCanOpenWindowsAutomatically(true);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        s.setMediaPlaybackRequiresUserGesture(true);
        // La web reconoce la app, su version y su canal por aqui: PlacetaEDUApp/1.1.0 (2; tienda)
        s.setUserAgentString(s.getUserAgentString() + " PlacetaEDUApp/" + version() + " (" + codigo() + "; " + Actualizador.CANAL + ")");
        CookieManager.getInstance().setAcceptCookie(true);
        w.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) { return navega(r.getUrl()); }

            @Override
            public void onPageStarted(WebView v, String url, Bitmap icono) { if (v == web) fallo = false; }

            @Override
            public void onReceivedError(WebView v, WebResourceRequest r, WebResourceError e) {
                if (v != web || !r.isForMainFrame()) return;
                fallo = true;
                pendiente = r.getUrl().toString();
                sinRed.setVisibility(View.VISIBLE);
                quitaSplash();
            }

            @Override
            public void onPageFinished(WebView v, String url) {
                if (v != web) return;
                if (!fallo) sinRed.setVisibility(View.GONE);
                quitaSplash();
                CookieManager.getInstance().flush();
            }
        });
        w.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView v, int p) {
                if (v != web) return;
                barra.setProgress(p);
                barra.setVisibility(p < 100 && splash == null ? View.VISIBLE : View.GONE);
            }

            @Override
            public boolean onCreateWindow(WebView v, boolean dialogo, boolean gesto, Message m) {
                if (!gesto) return false;
                abreEmergente();
                ((WebView.WebViewTransport) m.obj).setWebView(emergente);
                m.sendToTarget();
                return true;
            }

            @Override
            public void onCloseWindow(WebView v) { if (v == emergente) cierraEmergente(); }

            @Override
            public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> respuesta, FileChooserParams p) {
                if (eligiendo != null) eligiendo.onReceiveValue(null);
                eligiendo = respuesta;
                try {
                    startActivityForResult(p.createIntent(), ARCHIVO);
                } catch (ActivityNotFoundException e) {
                    eligiendo = null;
                    return false;
                }
                return true;
            }
        });
        w.setDownloadListener(new DownloadListener() {
            public void onDownloadStart(String url, String agente, String disposicion, String tipo, long largo) {
                Uri u = Uri.parse(url);
                if (!"https".equals(u.getScheme())) return;
                if (Build.VERSION.SDK_INT < 29) { fuera(u); return; }
                String nombre = URLUtil.guessFileName(url, disposicion, tipo);
                DownloadManager.Request r = new DownloadManager.Request(u).setTitle(nombre).setMimeType(tipo)
                        .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                        .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, nombre);
                String galleta = CookieManager.getInstance().getCookie(url);
                if (galleta != null && SITIO.equals(u.getHost())) r.addRequestHeader("Cookie", galleta);
                ((DownloadManager) getSystemService(Context.DOWNLOAD_SERVICE)).enqueue(r);
                Toast.makeText(MainActivity.this, "Descargando " + nombre, Toast.LENGTH_SHORT).show();
            }
        });
        return w;
    }

    /** Ventana secundaria (eleccion de cuenta, textos legales) con boton para cerrarla. */
    private void abreEmergente() {
        cierraEmergente();
        LinearLayout c = columna();
        c.setBackgroundColor(getResources().getColor(R.color.fondo));
        c.setClickable(true);
        Button cerrar = boton("✕  Cerrar", new View.OnClickListener() {
            public void onClick(View v) { cierraEmergente(); }
        });
        c.addView(cerrar, new LinearLayout.LayoutParams(-1, px(52)));
        emergente = nuevaWeb();
        c.addView(emergente, new LinearLayout.LayoutParams(-1, 0, 1));
        ventana = c;
        raiz.addView(ventana, lleno());
    }

    private void cierraEmergente() {
        if (ventana == null) return;
        raiz.removeView(ventana);
        final WebView vieja = emergente;
        ventana = null;
        emergente = null;
        ((ViewGroup) vieja.getParent()).removeView(vieja);
        raiz.post(new Runnable() {
            public void run() { vieja.destroy(); }
        });
    }

    private View pantallaInicio() {
        FrameLayout f = new FrameLayout(this);
        f.setBackgroundColor(getResources().getColor(R.color.fondo));
        f.setClickable(true);
        LinearLayout c = columna();
        ImageView logo = new ImageView(this);
        logo.setImageResource(R.drawable.logo);
        logo.setAdjustViewBounds(true);
        logo.setContentDescription("PlacetaEDU");
        int ancho = Math.min(getResources().getDisplayMetrics().widthPixels * 78 / 100, px(360));
        c.addView(logo, new LinearLayout.LayoutParams(ancho, -2));
        ProgressBar giro = new ProgressBar(this);
        LinearLayout.LayoutParams g = new LinearLayout.LayoutParams(px(34), px(34));
        g.topMargin = px(40);
        c.addView(giro, g);
        f.addView(c, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        TextView pie = texto("Grupo de La Placeta", 14, true);
        FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        p.bottomMargin = px(36);
        f.addView(pie, p);
        logo.setAlpha(0f);
        logo.setScaleX(.9f);
        logo.setScaleY(.9f);
        logo.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(500).start();
        return f;
    }

    /** El splash se ve como minimo 1,2 s para que no parpadee. */
    private void quitaSplash() {
        final View s = splash;
        if (s == null) return;
        long espera = Math.max(0, 1200 - (SystemClock.uptimeMillis() - arranque));
        s.postDelayed(new Runnable() {
            public void run() {
                if (splash != s) return;
                splash = null;
                s.animate().alpha(0f).setDuration(300).withEndAction(new Runnable() {
                    public void run() { raiz.removeView(s); }
                }).start();
            }
        }, espera);
    }

    private View pantallaSinRed() {
        LinearLayout c = columna();
        c.setBackgroundColor(getResources().getColor(R.color.fondo));
        c.setClickable(true);
        c.setPadding(px(32), 0, px(32), 0);
        ImageView icono = new ImageView(this);
        icono.setImageResource(R.mipmap.ic_frente);
        c.addView(icono, new LinearLayout.LayoutParams(px(160), px(160)));
        c.addView(texto("Sin conexión", 22, true));
        TextView t = texto("No se puede abrir el campus. Revisa tu conexión a internet.", 15, false);
        t.setPadding(0, px(10), 0, px(24));
        c.addView(t);
        c.addView(boton("Reintentar", new View.OnClickListener() {
            public void onClick(View v) {
                fallo = false;
                sinRed.setVisibility(View.GONE);
                web.loadUrl(pendiente);
            }
        }), new LinearLayout.LayoutParams(px(220), px(52)));
        return c;
    }

    private LinearLayout columna() {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.setGravity(Gravity.CENTER);
        return c;
    }

    private TextView texto(String s, int tamano, boolean negrita) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(tamano);
        t.setGravity(Gravity.CENTER);
        t.setTextColor(getResources().getColor(R.color.marca));
        if (negrita) t.setTypeface(Typeface.DEFAULT_BOLD);
        return t;
    }

    private Button boton(String s, View.OnClickListener alPulsar) {
        Button b = new Button(this);
        b.setText(s);
        b.setAllCaps(false);
        b.setTextSize(16);
        b.setTextColor(Color.WHITE);
        b.setBackgroundColor(getResources().getColor(R.color.marca));
        b.setOnClickListener(alPulsar);
        return b;
    }

    private static FrameLayout.LayoutParams lleno() { return new FrameLayout.LayoutParams(-1, -1); }

    private int px(int dp) { return Math.round(dp * getResources().getDisplayMetrics().density); }

    @SuppressWarnings("deprecation")
    private int codigo() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionCode;
        } catch (Exception e) {
            return 0;
        }
    }

    private String version() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception e) {
            return "0";
        }
    }

    @Override
    protected void onActivityResult(int pedido, int resultado, Intent datos) {
        if (pedido == ARCHIVO && eligiendo != null) {
            eligiendo.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultado, datos));
            eligiendo = null;
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (emergente != null) {
            if (emergente.canGoBack()) emergente.goBack(); else cierraEmergente();
        } else if (sinRed.getVisibility() != View.VISIBLE && web.canGoBack()) {
            web.goBack();
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        web.onResume();
        actualizador.comprueba(false);
        // Si se vuelve del navegador sin terminar el acceso, se quita la pantalla de espera de la web.
        if (enNavegador) {
            web.postDelayed(new Runnable() {
                public void run() { if (enNavegador) { enNavegador = false; web.reload(); } }
            }, 800);
        }
    }

    @Override
    protected void onPause() {
        CookieManager.getInstance().flush();
        web.onPause();
        super.onPause();
    }

    @Override
    protected void onSaveInstanceState(Bundle estado) {
        super.onSaveInstanceState(estado);
        web.saveState(estado);
    }
}
