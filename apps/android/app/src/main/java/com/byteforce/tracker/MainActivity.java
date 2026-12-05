// =====================================================================
//  BYTE FORCE - MainActivity.java: starts the Android app
//
//  What it is for:
//    - The first screen Android opens. It shows phone.html in a WebView.
//    - Connects the screen to PhoneBridge (data and accounts).
//    - Sets the colours of the top and bottom bars, and the Back button.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

package com.byteforce.tracker;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.webkit.JsResult;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** Shows the same app screen as the iPhone (phone.html) and connects it to PhoneBridge. */
public class MainActivity extends Activity {
    // A private, made-up web address for the page: it never reaches the internet, but gives
    // the page its own storage (language, theme) like the iPhone app.
    private static final String PAGE_ORIGIN = "https://app.byteforce.invalid/";

    // Replaces the page's fetch() with calls to PhoneBridge, exactly like the iPhone app's bridge.
    private static final String BRIDGE_SCRIPT =
            "<script>(()=>{const pend=new Map();let seq=0;" +
            "window.__bfReply=(id,raw)=>{const r=pend.get(id);if(r){pend.delete(id);r(raw)}};" +
            "window.fetch=async(input,options={})=>{const path=String(input);let op;" +
            "if(path==='/api/state')op='state';else if(path==='/api/update'&&options.method==='POST')op='update';" +
            "else if(path.startsWith('/auth/'))op=path.slice(6);else throw Error('Network disabled');" +
            "const payload=options.body?String(options.body):'';const id=++seq;" +
            "const raw=await new Promise(res=>{pend.set(id,res);BFNative.post(id,op,payload)});" +
            "const value=typeof raw==='string'?JSON.parse(raw):raw;" +
            "return {ok:!value.error,status:value.error?400:200,json:async()=>value,text:async()=>JSON.stringify(value)};};})();</script>";

    private WebView webView;
    private PhoneBridge bridge;

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        int bg = Color.rgb(9, 11, 18);
        webView = new WebView(this);
        webView.setBackgroundColor(bg);
        WebSettings ws = webView.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(true);
        ws.setAllowFileAccess(false);
        ws.setAllowContentAccess(false);
        ws.setSupportMultipleWindows(false);
        ws.setMediaPlaybackRequiresUserGesture(true);
        // Only our own page: every link or navigation away from it is blocked.
        webView.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) { return true; }
            @Override public void onPageFinished(WebView v, String url) { if (BuildConfig.DEBUG) android.util.Log.i("ByteForceBridge", "page loaded " + url); }
        });
        webView.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onConsoleMessage(android.webkit.ConsoleMessage m) {
                android.util.Log.i("ByteForcePage", m.messageLevel() + " " + m.message() + " (line " + m.lineNumber() + ")");
                return true;
            }
            @Override public boolean onJsConfirm(WebView v, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this).setTitle("Byte Force").setMessage(message)
                        .setPositiveButton("OK", (d, w) -> result.confirm())
                        .setNegativeButton("Cancel / Отмена / لغو", (d, w) -> result.cancel())
                        .setOnCancelListener(d -> result.cancel()).show();
                return true;
            }
            @Override public boolean onJsAlert(WebView v, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this).setTitle("Byte Force").setMessage(message)
                        .setPositiveButton("OK", (d, w) -> result.confirm()).setOnCancelListener(d -> result.confirm()).show();
                return true;
            }
        });
        bridge = new PhoneBridge(this, webView);
        webView.addJavascriptInterface(bridge, "BFNative");

        // Keep the page clear of the status bar and navigation bar (Android 15+ draws edge to edge).
        // The WebView sits inside a frame; the frame's padding keeps it below the status bar.
        android.widget.FrameLayout frame = new android.widget.FrameLayout(this);
        frame.setBackgroundColor(bg);
        frame.addView(webView, new android.widget.FrameLayout.LayoutParams(-1, -1));
        frame.setOnApplyWindowInsetsListener((v, insets) -> {
            int top, bottom, left, right;
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets i = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.ime());
                top = i.top; bottom = i.bottom; left = i.left; right = i.right;
            } else {
                top = insets.getSystemWindowInsetTop(); bottom = insets.getSystemWindowInsetBottom();
                left = insets.getSystemWindowInsetLeft(); right = insets.getSystemWindowInsetRight();
            }
            v.setPadding(left, top, right, bottom);
            return insets;
        });
        setContentView(frame);
        applyBars(this, bg, false);
        if (BuildConfig.DEBUG) selfTest();

        webView.loadDataWithBaseURL(PAGE_ORIGIN + "phone.html", pageWithBridge(), "text/html", "utf-8", null);
        bridge.handleRecoveryURL(getIntent() == null ? null : getIntent().getData());
    }

    /** Debug builds only: checks that the shared C++ engine runs on this phone (logged as ByteForceSelfTest). */
    private void selfTest() {
        try {
            String today = new java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(new java.util.Date());
            org.json.JSONObject st = new org.json.JSONObject("{\"expenses\":[],\"budgets\":{},\"closed\":[],\"customCategories\":[{\"name\":\"Kids\",\"emoji\":\"🧸\"}],\"currency\":\"USD\"}");
            String[] e = new String[1];
            org.json.JSONObject ok = TrackerLogic.applyOp(getCacheDir(), st, new org.json.JSONObject()
                    .put("action", "expense").put("amount", "450").put("category", "7").put("category_name", "Kids").put("date", today).put("note", "Çay ☕"), e);
            org.json.JSONObject bad = TrackerLogic.applyOp(getCacheDir(), st, new org.json.JSONObject()
                    .put("action", "expense").put("amount", "0").put("category", "1").put("date", today).put("note", ""), new String[1]);
            org.json.JSONObject cur = TrackerLogic.applyOp(getCacheDir(), ok, new org.json.JSONObject().put("action", "currency").put("code", "AFN"), new String[1]);
            boolean pass = ok != null && ok.getJSONArray("expenses").length() == 1
                    && ok.getJSONArray("expenses").getJSONObject(0).getInt("category") == 6
                    && "Çay ☕".equals(ok.getJSONArray("expenses").getJSONObject(0).getString("note"))
                    && "🧸".equals(ok.getJSONArray("customCategories").getJSONObject(0).getString("emoji"))
                    && bad == null
                    && cur.getJSONArray("expenses").getJSONObject(0).getLong("amount") == 5;
            android.util.Log.i("ByteForceSelfTest", pass ? "C++ engine PASS" : "C++ engine FAIL " + ok + " err=" + e[0]);
        } catch (Exception ex) {
            android.util.Log.e("ByteForceSelfTest", "C++ engine FAIL", ex);
        }
    }

    /** phone.html from the app's assets, with the bridge script placed before the page's own scripts. */
    private String pageWithBridge() {
        String html;
        try (InputStream in = getAssets().open("phone.html")) {
            ByteArrayOutputStream b = new ByteArrayOutputStream(); byte[] buf = new byte[16384]; int n;
            while ((n = in.read(buf)) > 0) b.write(buf, 0, n);
            html = b.toString(StandardCharsets.UTF_8.name());
        } catch (Exception e) {
            return "<p style='color:#fff;font-family:sans-serif;padding:24px'>The app page is missing. Reinstall the app.</p>";
        }
        int i = html.indexOf("<script");
        return i < 0 ? BRIDGE_SCRIPT + html : html.substring(0, i) + BRIDGE_SCRIPT + html.substring(i);
    }

    /** Status/navigation bar colours and icon colours for light or dark theme. */
    @SuppressWarnings("deprecation")
    static void applyBars(Activity a, int bg, boolean light) {
        a.getWindow().setStatusBarColor(bg);
        a.getWindow().setNavigationBarColor(bg);
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = a.getWindow().getInsetsController();
            if (c != null) {
                int mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                c.setSystemBarsAppearance(light ? mask : 0, mask);
            }
        } else {
            View d = a.getWindow().getDecorView();
            int f = d.getSystemUiVisibility();
            d.setSystemUiVisibility(light ? f | View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR : f & ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR);
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        bridge.handleRecoveryURL(intent.getData());
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (bridge != null) bridge.onResume();
    }

    @Override
    public void onBackPressed() {
        moveTaskToBack(true); // keep the app (and anything typed) instead of closing it
    }
}
