// =====================================================================
//  BYTE FORCE - PhoneBridge.java: online accounts and sync on Android
//
//  What it is for:
//    - Receives requests from the screen (phone.html) and answers them.
//    - Sign up, sign in, password reset and two-step code (Supabase).
//    - Offline mode: keeps changes in a queue and syncs when online.
//    The same job as PhoneCloud.mm on iPhone.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

package com.byteforce.tracker;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Everything the app screen asks for: sign-in, offline saving + sync, two-step verification.
 * The Android version of Project/PhoneCloud.mm, kept in the same order so both stay easy to compare.
 * All state lives on the main thread; network calls run in the background and report back to it.
 */
final class PhoneBridge {
    private static final String BASE = "https://qrvqherzmsrncrxydlib.supabase.co";
    // Publishable client key, not a service-role key. RLS and authenticated RPCs enforce access.
    private static final String PUBLIC_KEY = "sb_publishable_DRrjVg28yMvOmnYeESyH3Q_ny689Ui3";

    interface Result { void done(JSONObject obj, String err); }
    interface Done { void reply(JSONObject r); }
    interface TokenResult { void done(String token, String err); }
    interface SyncResult { void done(String err); }

    private final Activity activity;
    private final WebView webView;
    private final SecureStore store;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService net = Executors.newFixedThreadPool(3);

    private JSONObject session, snapshot, local;
    private boolean busy, recovery, syncing, offline;
    private String callbackError, cacheUser;
    private JSONArray queue = new JSONArray();
    private int failed;
    private double syncedAt;
    private final List<SyncResult> syncWaiters = new ArrayList<>();
    private List<TokenResult> tokenWaiters;
    private final Runnable retry = () -> sync(null);

    PhoneBridge(Activity activity, WebView webView) {
        this.activity = activity;
        this.webView = webView;
        this.store = new SecureStore(activity);
        session = store.read("session");
        recovery = session != null && session.optBoolean("recovery");
    }

    // ---------- helpers ----------
    private static JSONObject obj(Object... kv) {
        JSONObject o = new JSONObject();
        try { for (int i = 0; i < kv.length; i += 2) o.put((String) kv[i], kv[i + 1]); } catch (Exception ignored) {}
        return o;
    }
    private static JSONObject err(String e) { return obj("error", e); }
    private static double now() { return System.currentTimeMillis() / 1000.0; }
    private String s(String k) { return session == null ? "" : session.optString(k, ""); }

    private static JSONObject jwtClaims(String jwt) {
        try { return new JSONObject(new String(Base64.decode(jwt.split("\\.")[1], Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP), StandardCharsets.UTF_8)); }
        catch (Exception e) { return new JSONObject(); }
    }
    private static boolean isAAL2(String jwt) { return "aal2".equals(jwtClaims(jwt).optString("aal")); }
    private static JSONObject verifiedTOTP(JSONObject user) {
        JSONArray f = user == null ? null : user.optJSONArray("factors");
        for (int i = 0; f != null && i < f.length(); i++) {
            JSONObject x = f.optJSONObject(i);
            if (x != null && "totp".equals(x.optString("factor_type")) && "verified".equals(x.optString("status"))) return x;
        }
        return null;
    }
    private static boolean safeId(String s) { return s != null && s.length() >= 10 && s.length() <= 64 && s.matches("[0-9a-fA-F-]+"); }
    private static boolean validCode(String c) { return c != null && c.matches("[0-9]{6}"); }

    // ---------- the screen talks to us here ----------
    @JavascriptInterface
    public void post(int id, String op, String payload) {
        if (BuildConfig.DEBUG) android.util.Log.i("ByteForceBridge", "request " + id + " " + op);
        main.post(() -> handle(op == null ? "" : op, payload == null ? "" : payload, r -> sendReply(id, r)));
    }

    private void sendReply(int id, JSONObject r) {
        if (BuildConfig.DEBUG) android.util.Log.i("ByteForceBridge", "reply " + id + (r.has("error") ? " error=" + r.optString("error") : " ok"));
        webView.evaluateJavascript("window.__bfReply(" + id + "," + JSONObject.quote(r.toString()) + ")", null);
    }
    private void pushState() {
        if (local == null) return;
        webView.evaluateJavascript("window.dispatchEvent(new CustomEvent('phoneSync',{detail:" + stateReply() + "}))", null);
    }
    private void notifyChanged() { webView.evaluateJavascript("window.dispatchEvent(new Event('phoneAuthChanged'))", null); }

    void onResume() { if (session != null && !recovery) sync(null); }


    // ---------- offline cache ----------
    private File cacheFile() {
        String uid = s("user_id");
        if (!safeId(uid)) return null;
        File dir = new File(activity.getFilesDir(), "PhoneSync");
        dir.mkdirs();
        return new File(dir, uid.toLowerCase() + ".json.enc");
    }
    private void loadCache() {
        String uid = session == null ? null : session.optString("user_id", null);
        if (uid == null || uid.equals(cacheUser)) return;
        cacheUser = uid; snapshot = null; local = null; queue = new JSONArray(); failed = 0; syncedAt = 0; offline = false;
        File f = cacheFile();
        JSONObject c = f == null ? null : store.readFile(f);
        if (c == null || c.optJSONObject("server") == null) return;
        snapshot = c.optJSONObject("server");
        JSONArray q = c.optJSONArray("queue");
        if (q != null) queue = q;
        syncedAt = c.optDouble("syncedAt", 0);
        recompute();
    }
    private boolean saveCache() {
        File f = cacheFile();
        if (f == null || snapshot == null) return false;
        return store.writeFile(f, obj("server", snapshot, "queue", queue, "syncedAt", syncedAt));
    }
    private void forgetCache(boolean deleteFile) {
        if (deleteFile) { File f = cacheFile(); if (f != null) f.delete(); }
        cacheUser = null; snapshot = null; local = null; queue = new JSONArray(); failed = 0; offline = false;
        main.removeCallbacks(retry);
    }
    private void recompute() {
        if (snapshot == null) { local = null; return; }
        JSONObject st = snapshot;
        for (int i = 0; i < queue.length(); i++) {
            JSONObject n = TrackerLogic.applyOp(activity.getCacheDir(), st, queue.optJSONObject(i).optJSONObject("p"), null);
            if (n != null) st = n;
        }
        local = st;
    }
    private JSONObject stateReply() {
        JSONObject r = TrackerLogic.copy(local);
        try { r.put("sync", obj("pending", queue.length(), "offline", offline, "failed", failed, "syncedAt", syncedAt)); } catch (Exception ignored) {}
        failed = 0;
        return r;
    }

    // ---------- network ----------
    private void http(String path, String method, JSONObject body, String token, Result cb) {
        net.execute(() -> {
            JSONObject out = null; String error = null;
            try {
                HttpURLConnection c = (HttpURLConnection) new URL(BASE + path).openConnection();
                c.setRequestMethod(method);
                c.setConnectTimeout(25000); c.setReadTimeout(25000);
                c.setRequestProperty("apikey", PUBLIC_KEY);
                c.setRequestProperty("Content-Type", "application/json");
                if (token != null && !token.isEmpty()) c.setRequestProperty("Authorization", "Bearer " + token);
                if (body != null) {
                    c.setDoOutput(true);
                    try (OutputStream o = c.getOutputStream()) { o.write(body.toString().getBytes(StandardCharsets.UTF_8)); }
                }
                int status = c.getResponseCode();
                InputStream in = status >= 400 ? c.getErrorStream() : c.getInputStream();
                String text = "";
                if (in != null) {
                    ByteArrayOutputStream b = new ByteArrayOutputStream(); byte[] buf = new byte[8192]; int n;
                    while ((n = in.read(buf)) > 0) b.write(buf, 0, n);
                    in.close(); text = b.toString("UTF-8");
                }
                JSONObject o;
                try { o = text.trim().startsWith("{") ? new JSONObject(text) : new JSONObject(); } catch (Exception e) { o = new JSONObject(); }
                if (status < 200 || status >= 300) {
                    String code = o.has("error_code") ? o.optString("error_code") : o.optString("code", "");
                    String message = o.has("msg") ? o.optString("msg") : o.has("message") ? o.optString("message") : o.optString("error_description", "Request failed");
                    if (code.equals("40001")) message = "sync_conflict";
                    else if (code.equals("P0001")) message = "rejected:" + message; // the server checked this change and said no
                    else if (message.equals("mfa_required") || code.equals("insufficient_aal")) message = "mfa_required";
                    else if (code.startsWith("mfa_verification") || code.equals("mfa_challenge_expired") || message.toLowerCase().contains("totp")) message = "mfa_invalid";
                    else if (code.startsWith("mfa_") && code.endsWith("not_enabled")) message = "mfa_unavailable";
                    else if (code.equals("email_address_not_authorized") || message.toLowerCase().contains("email address not authorized")) message = "email_service_required";
                    else if (status == 429) message = "rate_limited";
                    else if (code.equals("email_not_confirmed")) message = "email_not_confirmed";
                    else if (code.equals("invalid_credentials")) message = "invalid_credentials";
                    error = message;
                } else out = o;
            } catch (Exception e) { error = "network_error"; }
            final JSONObject fo = out; final String fe = error;
            main.post(() -> cb.done(fo, fe));
        });
    }

    private boolean saveSession(JSONObject raw, boolean rec) {
        if (raw == null) return false;
        JSONObject user = raw.optJSONObject("user");
        String access = raw.optString("access_token", null), refresh = raw.optString("refresh_token", null);
        if (access == null || refresh == null || user == null || user.optString("id", null) == null) return false;
        JSONObject ns = obj("access_token", access, "refresh_token", refresh, "user_id", user.optString("id"),
                "email", user.optString("email", ""), "expires_at", now() + raw.optDouble("expires_in", 0), "recovery", rec);
        boolean sameUser = session != null && user.optString("id").equals(session.optString("user_id"));
        // Still waiting for the authenticator code? Keep waiting until a session passes it (aal2).
        if (sameUser && session.optBoolean("mfa") && !isAAL2(access)) try { ns.put("mfa", true); } catch (Exception ignored) {}
        if (!store.write("session", ns)) return false;
        if (!sameUser) forgetCache(false);
        session = ns; recovery = rec;
        return true;
    }

    private void token(TokenResult cb) {
        if (session == null) { cb.done(null, "auth_required"); return; }
        if (session.optDouble("expires_at", 0) > now() + 60) { cb.done(s("access_token"), null); return; }
        // Only one refresh at a time: a refresh token can be used once, so callers wait for the same result.
        if (tokenWaiters != null) { tokenWaiters.add(cb); return; }
        tokenWaiters = new ArrayList<>(); tokenWaiters.add(cb);
        http("/auth/v1/token?grant_type=refresh_token", "POST", obj("refresh_token", s("refresh_token")), null, (result, error) -> {
            List<TokenResult> waiters = tokenWaiters; tokenWaiters = null; String tok = null;
            if (error != null) { if (!error.equals("network_error")) { store.write("session", null); forgetCache(false); session = null; } }
            else if (!saveSession(result, recovery)) error = "secure_storage_error";
            else tok = s("access_token");
            for (TokenResult w : waiters) w.done(tok, error);
        });
    }

    // ---------- two-step verification ----------
    private boolean setMfaPending(boolean pending) {
        if (session == null) return false;
        JSONObject ns = TrackerLogic.copy(session);
        try { ns.put("mfa", pending); } catch (Exception ignored) {}
        if (!store.write("session", ns)) return false;
        session = ns; return true;
    }
    /** Asks for a one-time challenge, then checks the 6-digit code. Success = a stronger (aal2) session. */
    private void verifyCode(String code, String fid, String token, Result cb) {
        if (!safeId(fid) || !validCode(code)) { cb.done(null, "mfa_invalid"); return; }
        String base = "/auth/v1/factors/" + fid;
        http(base + "/challenge", "POST", new JSONObject(), token, (ch, e) -> {
            if (e != null || ch == null || ch.optString("id", null) == null) { cb.done(null, e != null ? e : "mfa_invalid"); return; }
            http(base + "/verify", "POST", obj("challenge_id", ch.optString("id"), "code", code), token, cb);
        });
    }
    private void deleteFactors(List<String> ids, String token, Runnable next) {
        if (ids.isEmpty()) { next.run(); return; }
        http("/auth/v1/factors/" + ids.get(0), "DELETE", null, token, (r, e) -> deleteFactors(ids.subList(1, ids.size()), token, next));
    }
    private void mfaOperation(String op, Map<String, String> p, Done done) {
        if (session == null || recovery) { done.reply(err("auth_required")); return; }
        String code = p.containsKey("code") ? p.get("code") : "";
        if (session.optBoolean("mfa") && !op.equals("mfa_verify")) { done.reply(err("mfa_required")); return; }
        token((tok, e0) -> {
            if (e0 != null) { done.reply(err(e0)); return; }
            http("/auth/v1/user", "GET", null, tok, (u, e) -> {
                if (e != null) { done.reply(err(e)); return; }
                JSONObject f = verifiedTOTP(u);
                if (op.equals("mfa_status")) { done.reply(obj("enabled", f != null)); return; }
                if (op.equals("mfa_verify") && f == null) { setMfaPending(false); done.reply(obj("signedIn", true, "email", s("email"))); sync(null); return; }
                if (op.equals("mfa_verify") || op.equals("mfa_confirm") || op.equals("mfa_disable")) {
                    if (op.equals("mfa_disable") && f == null) { done.reply(obj("enabled", false)); return; }
                    String fid = op.equals("mfa_confirm") ? p.get("factor") : f.optString("id");
                    verifyCode(code, fid, tok, (ns, e2) -> {
                        if (e2 != null) { done.reply(err(e2)); return; }
                        if (!saveSession(ns, false) || !setMfaPending(false)) { done.reply(err("secure_storage_error")); return; }
                        if (op.equals("mfa_disable")) {
                            http("/auth/v1/factors/" + fid, "DELETE", null, s("access_token"), (r, e3) -> done.reply(e3 != null ? err(e3) : obj("enabled", false)));
                            return;
                        }
                        done.reply(obj("enabled", true, "signedIn", true, "email", s("email")));
                        sync(null);
                    });
                    return;
                }
                if (op.equals("mfa_enroll")) {
                    if (f != null) { done.reply(err("mfa_already_on")); return; }
                    // Remove unfinished earlier attempts first, so a new setup always starts clean.
                    List<String> old = new ArrayList<>();
                    JSONArray all = u.optJSONArray("factors");
                    for (int i = 0; all != null && i < all.length(); i++) {
                        JSONObject x = all.optJSONObject(i);
                        if (x != null && "totp".equals(x.optString("factor_type")) && !"verified".equals(x.optString("status")) && safeId(x.optString("id"))) old.add(x.optString("id"));
                    }
                    deleteFactors(old, tok, () -> http("/auth/v1/factors", "POST",
                            obj("factor_type", "totp", "issuer", "Byte Force", "friendly_name", "Authenticator " + (long) now()), tok, (r, e4) -> {
                                if (e4 != null) { done.reply(err(e4)); return; }
                                JSONObject t = r.optJSONObject("totp");
                                if (!safeId(r.optString("id")) || t == null) { done.reply(err("mfa_unavailable")); return; }
                                done.reply(obj("factor", r.optString("id"), "secret", t.optString("secret", ""), "uri", t.optString("uri", ""), "qr", t.optString("qr_code", "")));
                            }));
                    return;
                }
                done.reply(err("Unknown operation"));
            });
        });
    }

    // ---------- sync with the server ----------
    // Downloads the latest server state, then sends waiting changes one by one, oldest first.
    // Each change has its own id, so the server ignores one it already saved.
    // No internet -> stop and try again later. Server refuses a change -> drop that one and tell the user.
    private void sync(SyncResult cb) {
        if (cb != null) syncWaiters.add(cb);
        if (syncing) return;
        if (session == null || recovery) { endSync("auth_required"); return; }
        if (session.optBoolean("mfa")) { endSync("mfa_required"); return; }
        loadCache(); syncing = true;
        String user = s("user_id");
        token((tok, e0) -> {
            if (e0 != null || !user.equals(s("user_id"))) { endSync(e0 != null ? e0 : "auth_required"); return; }
            http("/rest/v1/rpc/byteforce_action", "POST", obj("p", obj("action", "state")), tok, (st, e) -> {
                if (!user.equals(s("user_id"))) { endSync("auth_required"); return; }
                if (e != null) { endSync(e); return; }
                snapshot = st; flush(tok, user);
            });
        });
    }
    private void flush(String tok, String user) {
        if (queue.length() == 0) { syncedAt = now(); recompute(); saveCache(); endSync(null); return; }
        JSONObject op = queue.optJSONObject(0);
        JSONObject params = TrackerLogic.copy(op.optJSONObject("p"));
        try { params.put("op_id", op.optString("id")); } catch (Exception ignored) {}
        http("/rest/v1/rpc/byteforce_action", "POST", obj("p", params), tok, (st, e) -> {
            if (!user.equals(s("user_id"))) { endSync("auth_required"); return; }
            if (e != null && !e.startsWith("rejected:")) { recompute(); saveCache(); endSync(e); return; }
            if (st != null) snapshot = st; else failed++;
            if (queue.length() > 0 && op.optString("id").equals(queue.optJSONObject(0).optString("id"))) queue.remove(0);
            saveCache(); flush(tok, user);
        });
    }
    private void endSync(String e) {
        syncing = false; offline = "network_error".equals(e);
        // Two-step verification was turned on from another phone: this phone must enter a code.
        if ("mfa_required".equals(e) && session != null && !session.optBoolean("mfa")) { setMfaPending(true); notifyChanged(); }
        List<SyncResult> waiters = new ArrayList<>(syncWaiters); syncWaiters.clear();
        pushState();
        for (SyncResult w : waiters) w.done(e);
        main.removeCallbacks(retry);
        if (session != null && !recovery && (queue.length() > 0 || offline)) main.postDelayed(retry, 30000);
    }

    // ---------- email links (confirmation, password reset) ----------
    void handleRecoveryURL(Uri url) {
        if (url == null || !"byteforce-auth".equals(url.getScheme()) || !"callback".equals(url.getHost())) return;
        // Ignore implicit access-token fragments; only a PKCE-bound code is accepted.
        String code = url.getQueryParameter("code");
        if (code == null || code.isEmpty()) {
            String d = url.getQueryParameter("error_description");
            callbackError = d != null ? d : "email_confirmed";
            notifyChanged(); return;
        }
        // A sign-up confirmation (valid 2 days) or a password reset (valid 30 minutes): try the newest one first.
        List<Object[]> flows = new ArrayList<>();
        JSONObject pr = store.read("pendingRecovery"), ps = store.read("pendingSignup");
        if (pr != null && now() - pr.optDouble("created", 0) <= 1800) flows.add(new Object[]{"pendingRecovery", pr});
        if (ps != null && now() - ps.optDouble("created", 0) <= 172800) flows.add(new Object[]{"pendingSignup", ps});
        flows.sort((a, b) -> Double.compare(((JSONObject) b[1]).optDouble("created"), ((JSONObject) a[1]).optDouble("created")));
        if (flows.isEmpty()) { callbackError = pr != null ? "recovery_expired" : "email_confirmed"; notifyChanged(); return; }
        if (busy) { callbackError = "Try opening the email link again."; notifyChanged(); return; }
        busy = true;
        exchange(code, flows, null);
    }

    private void exchange(String code, List<Object[]> flows, String lastError) {
        if (flows.isEmpty()) { busy = false; callbackError = lastError != null ? lastError : "email_confirmed"; notifyChanged(); return; }
        String kind = (String) flows.get(0)[0];
        JSONObject p = (JSONObject) flows.get(0)[1];
        List<Object[]> rest = flows.subList(1, flows.size());
        http("/auth/v1/token?grant_type=pkce", "POST", obj("auth_code", code, "code_verifier", p.optString("verifier")), null, (ns, e) -> {
            if (e != null) { exchange(code, rest, e); return; }
            boolean rec = kind.equals("pendingRecovery");
            store.write(kind, null); busy = false;
            if (!saveSession(ns, rec)) callbackError = "secure_storage_error";
            // A new account was confirmed on this phone: signed in straight away, no typing again.
            else if (!rec) setMfaPending(verifiedTOTP(ns.optJSONObject("user")) != null && !isAAL2(ns.optString("access_token")));
            notifyChanged();
        });
    }

    /** PKCE: a one-time secret kept on this phone; only its hash goes into the email link request. */
    private static String[] newPKCE() {
        try {
            String verifier = SecureStore.randomUrlSafe(32);
            String challenge = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.getBytes(StandardCharsets.UTF_8)), Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
            return new String[]{verifier, challenge};
        } catch (Exception e) { return null; }
    }

    // ---------- every request from the screen ----------
    private void handle(String op, String payload, Done reply) {
        if (payload.length() > 20000) { reply.reply(err("Invalid request")); return; }
        Map<String, String> p = TrackerLogic.parameters(payload);
        if (op.equals("theme")) {
            String choice = p.get("theme");
            boolean light = "light".equals(choice);
            if (!light && !"dark".equals(choice)) { reply.reply(err("Invalid theme")); return; }
            int bg = light ? Color.rgb(246, 243, 237) : Color.rgb(9, 11, 18);
            webView.setBackgroundColor(bg);
            activity.getWindow().getDecorView().setBackgroundColor(bg);
            MainActivity.applyBars(activity, bg, light);
            reply.reply(obj("theme", choice)); return;
        }
        if (busy) { reply.reply(err("busy")); return; }
        busy = true;
        Done done = r -> { busy = false; reply.reply(r == null ? new JSONObject() : r); };
        String email = p.containsKey("email") ? p.get("email").trim() : "";
        String password = p.containsKey("password") ? p.get("password") : "";

        if (op.equals("session")) {
            String notice = callbackError; callbackError = null;
            done.reply(obj("signedIn", session != null, "recovery", recovery, "email", s("email"), "notice", notice == null ? "" : notice,
                    "mfaRequired", session != null && session.optBoolean("mfa")));
            return;
        }
        if (op.equals("signup") || op.equals("signin")) {
            if (email.length() < 3 || email.length() > 254 || !email.contains("@") || password.length() < 10) { done.reply(err("invalid_form")); return; }
            boolean signup = op.equals("signup");
            String path = signup ? "/auth/v1/signup?redirect_to=byteforce-auth%3A%2F%2Fcallback" : "/auth/v1/token?grant_type=password";
            JSONObject body = obj("email", email, "password", password);
            if (signup) {
                // The confirmation link then carries a code that signs the new account in on this phone.
                String[] pk = newPKCE();
                if (pk == null || !store.write("pendingSignup", obj("verifier", pk[0], "created", now()))) { done.reply(err("secure_storage_error")); return; }
                try { body.put("code_challenge", pk[1]); body.put("code_challenge_method", "s256"); } catch (Exception ignored) {}
            }
            http(path, "POST", body, null, (ns, e) -> {
                if (e != null) { if (signup) store.write("pendingSignup", null); done.reply(err(e)); return; }
                if (signup) { done.reply(obj("verificationSent", true)); return; }
                if (!saveSession(ns, false)) { done.reply(err("secure_storage_error")); return; }
                // Two-step verification on: the password alone is not enough, ask for the authenticator code.
                boolean needCode = verifiedTOTP(ns.optJSONObject("user")) != null && !isAAL2(ns.optString("access_token"));
                if (!setMfaPending(needCode)) { done.reply(err("secure_storage_error")); return; }
                done.reply(needCode ? obj("mfaRequired", true, "email", s("email")) : obj("signedIn", true, "email", s("email")));
            });
            return;
        }
        if (op.equals("recover")) {
            if (email.isEmpty() || !email.contains("@")) { done.reply(err("invalid_form")); return; }
            String verifier = SecureStore.randomUrlSafe(32), challenge;
            try { challenge = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.getBytes(StandardCharsets.UTF_8)), Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP); }
            catch (Exception ex) { done.reply(err("secure_storage_error")); return; }
            if (!store.write("pendingRecovery", obj("verifier", verifier, "created", now()))) { done.reply(err("secure_storage_error")); return; }
            http("/auth/v1/recover?redirect_to=byteforce-auth%3A%2F%2Fcallback", "POST", obj("email", email, "code_challenge", challenge, "code_challenge_method", "s256"), null, (r, e) -> {
                if (e != null) store.write("pendingRecovery", null);
                done.reply(e != null ? err(e) : obj("emailSent", true));
            });
            return;
        }
        if (op.equals("resend")) {
            http("/auth/v1/resend", "POST", obj("type", "signup", "email", email, "email_redirect_to", "byteforce-auth://callback"), null,
                    (r, e) -> done.reply(e != null ? err(e) : obj("emailSent", true)));
            return;
        }
        if (op.equals("signout")) {
            // Changes not yet sent stay on this phone (encrypted) and are sent at the next sign-in.
            loadCache();
            if (queue.length() > 0 && !"1".equals(p.get("force"))) { done.reply(obj("error", "unsynced_changes", "pending", queue.length())); return; }
            boolean keep = queue.length() > 0;
            String tok = s("access_token");
            forgetCache(!keep);
            if (!store.write("session", null)) { done.reply(err("secure_storage_error")); return; }
            store.write("pendingRecovery", null); session = null; recovery = false;
            if (!tok.isEmpty()) http("/auth/v1/logout?scope=local", "POST", new JSONObject(), tok, (r, e) -> done.reply(obj("signedIn", false)));
            else done.reply(obj("signedIn", false));
            return;
        }
        if (op.equals("password")) {
            if (!recovery || password.length() < 10) { done.reply(err("recovery_required")); return; }
            String code = p.containsKey("code") ? p.get("code") : "";
            token((tok, e0) -> {
                if (e0 != null) { done.reply(err(e0)); return; }
                java.util.function.Consumer<String> put = tk -> http("/auth/v1/user", "PUT", obj("password", password), tk, (r, e) -> {
                    if (e != null) { done.reply(err(e)); return; }
                    recovery = false;
                    JSONObject ns = TrackerLogic.copy(session);
                    try { ns.put("recovery", false); ns.put("mfa", false); } catch (Exception ignored) {}
                    session = ns;
                    if (!store.write("session", ns)) { done.reply(err("secure_storage_error")); return; }
                    done.reply(obj("signedIn", true));
                });
                // With two-step verification on, a reset link alone cannot change the password: the code is needed too.
                http("/auth/v1/user", "GET", null, tok, (u, e) -> {
                    if (e != null) { done.reply(err(e)); return; }
                    JSONObject f = verifiedTOTP(u);
                    if (f == null || isAAL2(tok)) { put.accept(tok); return; }
                    if (!validCode(code)) { done.reply(err("mfa_required")); return; }
                    verifyCode(code, f.optString("id"), tok, (s2, e2) -> {
                        if (e2 != null) { done.reply(err(e2)); return; }
                        if (!saveSession(s2, true)) { done.reply(err("secure_storage_error")); return; }
                        put.accept(s("access_token"));
                    });
                });
            });
            return;
        }
        if (recovery) { done.reply(err("recovery_required")); return; }
        if (session == null) { done.reply(err("auth_required")); return; }
        if (op.equals("mfa_copy")) {
            String t = p.containsKey("text") ? p.get("text") : "";
            if (t.isEmpty() || t.length() > 64) { done.reply(err("invalid_form")); return; }
            ((ClipboardManager) activity.getSystemService(Context.CLIPBOARD_SERVICE)).setPrimaryClip(ClipData.newPlainText("Byte Force key", t));
            done.reply(obj("copied", true)); return;
        }
        if (op.equals("mfa_open")) {
            Uri u = Uri.parse(p.containsKey("uri") ? p.get("uri") : "");
            if (!"otpauth".equals(u.getScheme())) { done.reply(err("invalid_form")); return; }
            try { activity.startActivity(new Intent(Intent.ACTION_VIEW, u)); done.reply(obj("opened", true)); }
            catch (ActivityNotFoundException ex) { done.reply(err("no_authenticator")); }
            return;
        }
        if (Arrays.asList("mfa_status", "mfa_enroll", "mfa_confirm", "mfa_disable", "mfa_verify").contains(op)) { mfaOperation(op, p, done); return; }
        if (session.optBoolean("mfa")) { done.reply(err("mfa_required")); return; }
        if (op.equals("state")) {
            // Show what is saved on this phone right away (works offline), then sync in the background.
            loadCache();
            if (local != null) { done.reply(stateReply()); sync(null); return; }
            // First time on this phone for this account: one online load is needed.
            sync(e -> done.reply(local == null ? err(e != null ? e : "network_error") : stateReply()));
            return;
        }
        if (op.equals("update")) {
            loadCache();
            if (local == null) { done.reply(err("sync_conflict")); return; }
            JSONObject params = new JSONObject();
            try {
                for (String k : new String[]{"action", "amount", "category", "date", "note", "month", "name", "emoji", "code"})
                    if (p.containsKey(k)) params.put(k, p.get(k));
                String a = params.optString("action");
                if (!Arrays.asList("expense", "category", "delete_category", "budget", "reward", "currency").contains(a)) { done.reply(err("Unknown operation")); return; }
                if (a.equals("currency") && !params.optString("code").matches("[A-Z]{3}")) { done.reply(err("invalid_form")); return; }
                int cat = params.optInt("category", 0) - 1;
                JSONArray custom = local.optJSONArray("customCategories");
                if (a.equals("expense") && cat >= 6) {
                    if (custom == null || cat - 6 >= custom.length()) { done.reply(err("sync_conflict")); return; }
                    params.put("category_name", custom.getJSONObject(cat - 6).getString("name"));
                    params.put("category_emoji", custom.getJSONObject(cat - 6).getString("emoji"));
                }
            } catch (Exception ex) { done.reply(err("invalid_form")); return; }
            String[] invalid = new String[1];
            JSONObject next = TrackerLogic.applyOp(activity.getCacheDir(), local, params, invalid);
            if (next == null) { done.reply(err(invalid[0] != null ? invalid[0] : "Validation failed")); return; }
            queue.put(obj("id", UUID.randomUUID().toString().toLowerCase(), "p", params));
            if (!saveCache()) { queue.remove(queue.length() - 1); done.reply(err("secure_storage_error")); return; }
            local = next; done.reply(stateReply()); sync(null);
            return;
        }
        if (!op.equals("delete_account")) { done.reply(err("Unknown operation")); return; }
        token((tok, e0) -> {
            if (e0 != null) { done.reply(err(e0)); return; }
            // Fresh password verification prevents accidental deletion from a stale signed-in session.
            if (password.isEmpty()) { done.reply(err("invalid_credentials")); return; }
            http("/auth/v1/token?grant_type=password", "POST", obj("email", s("email"), "password", password), null, (fresh, error) -> {
                JSONObject fu = fresh == null ? null : fresh.optJSONObject("user");
                if (error != null || fu == null || !fu.optString("id").equals(s("user_id"))) { done.reply(err(error != null ? error : "invalid_credentials")); return; }
                java.util.function.Consumer<String> remove = tk -> http("/rest/v1/rpc/byteforce_delete_my_account", "POST", new JSONObject(), tk, (r, e) -> {
                    if (e != null) { done.reply(err(e)); return; }
                    forgetCache(true); store.write("session", null); store.write("pendingRecovery", null); session = null;
                    done.reply(obj("deleted", true));
                });
                JSONObject f = verifiedTOTP(fu);
                if (f == null) { remove.accept(fresh.optString("access_token")); return; }
                // Two-step verification on: deleting the account needs the authenticator code too.
                String code = p.containsKey("code") ? p.get("code") : "";
                if (!validCode(code)) { done.reply(err("mfa_required")); return; }
                verifyCode(code, f.optString("id"), fresh.optString("access_token"), (s2, e2) -> {
                    if (e2 != null) { done.reply(err(e2)); return; }
                    remove.accept(s2.optString("access_token"));
                });
            });
        });
    }
}
