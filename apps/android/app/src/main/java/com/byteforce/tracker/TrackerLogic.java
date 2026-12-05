// =====================================================================
//  BYTE FORCE - TrackerLogic.java: tracker rules for offline changes
//
//  What it is for:
//    Applies one change (add expense, budget, category, currency ...) to the
//    data on the phone while offline, with the same checks as the C++ engine.
//    Also handles currencies: UZS has no cents, USD has cents (4.50 = 450).
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

package com.byteforce.tracker;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Applies changes to an account's data on the phone, the same way the server does later.
 * Mirrors ApplyOp / NativeRun in Project/PhoneCloud.mm; the C++ engine does the checking.
 */
final class TrackerLogic {
    private TrackerLogic() {}

    /** Amounts are stored in the currency's smallest unit. Must match phone.html and Backend/005_cents.sql. */
    static final List<String> ZERO_DECIMAL = Arrays.asList("AFN", "UZS", "IRR", "JPY", "KZT", "KGS");
    static int decimals(String code) { return code == null || code.isEmpty() || ZERO_DECIMAL.contains(code) ? 0 : 2; }

    static Map<String, String> parameters(String payload) {
        Map<String, String> d = new HashMap<>();
        for (String part : payload.split("&")) {
            int i = part.indexOf('=');
            if (i < 0) continue;
            try { d.put(URLDecoder.decode(part.substring(0, i), "UTF-8"), URLDecoder.decode(part.substring(i + 1), "UTF-8")); }
            catch (Exception ignored) {}
        }
        return d;
    }

    static String formEncode(JSONObject p) {
        StringBuilder b = new StringBuilder();
        for (Iterator<String> it = p.keys(); it.hasNext(); ) {
            String k = it.next();
            try {
                if (b.length() > 0) b.append('&');
                b.append(URLEncoder.encode(k, "UTF-8")).append('=').append(URLEncoder.encode(p.optString(k), "UTF-8"));
            } catch (Exception ignored) {}
        }
        return b.toString();
    }

    static JSONObject copy(JSONObject o) {
        try { return new JSONObject(o.toString()); } catch (JSONException e) { return new JSONObject(); }
    }

    static int categoryIndex(JSONArray custom, String name) {
        if (name == null) return -1;
        for (int i = 0; i < custom.length(); i++) {
            JSONObject c = custom.optJSONObject(i);
            if (c != null && name.equals(c.optString("name", null))) return i;
        }
        return -1;
    }

    /** One change applied to a state. Returns the new state, or null with error[0] set. */
    static JSONObject applyOp(File tmpDir, JSONObject state, JSONObject params, String[] error) {
        try {
            String a = params.optString("action");
            JSONObject next = copy(state);
            if (a.equals("currency")) {
                // Same rescale as the server: whole-unit <-> cents currencies (x100 or /100, rounded, min 1).
                int from = decimals(state.optString("currency", "")), to = decimals(params.optString("code"));
                if (from != to) {
                    JSONArray ex = new JSONArray(), old = state.optJSONArray("expenses");
                    for (int i = 0; old != null && i < old.length(); i++) {
                        JSONObject e = copy(old.getJSONObject(i));
                        e.put("amount", convert(e.getLong("amount"), from, to));
                        ex.put(e);
                    }
                    JSONObject bu = new JSONObject(), ob = state.optJSONObject("budgets");
                    if (ob != null) for (Iterator<String> it = ob.keys(); it.hasNext(); ) { String k = it.next(); bu.put(k, convert(ob.getLong(k), from, to)); }
                    next.put("expenses", ex);
                    next.put("budgets", bu);
                }
                next.put("currency", params.getString("code"));
                return next;
            }
            JSONObject q = new JSONObject();
            for (String k : new String[]{"action", "amount", "category", "date", "note", "month", "name", "emoji"})
                if (params.has(k)) q.put(k, params.getString(k));
            JSONArray custom = state.optJSONArray("customCategories");
            if (custom == null) custom = new JSONArray();
            if (a.equals("expense") && params.has("category_name")) {
                int i = categoryIndex(custom, params.getString("category_name"));
                q.put("category", i < 0 ? "6" : String.valueOf(i + 7));
            }
            if (a.equals("delete_category")) {
                int i = categoryIndex(custom, params.optString("name", null));
                if (i < 0) return state; // already gone
                q.put("category", String.valueOf(i + 7));
                q.put("emoji", custom.getJSONObject(i).getString("emoji"));
            }
            JSONObject s = nativeRun(tmpDir, state, formEncode(q));
            if (s.has("error")) { if (error != null) error[0] = s.optString("error", "Validation failed"); return null; }
            for (String k : new String[]{"expenses", "budgets", "closed", "customCategories", "xp", "today"})
                if (s.has(k)) next.put(k, s.get(k));
            return next;
        } catch (Exception e) {
            if (error != null) error[0] = "Validation failed";
            return null;
        }
    }

    private static long convert(long v, int from, int to) { return to > from ? v * 100 : Math.max(1L, (v + 50) / 100); }

    /** Same text format and quoting as std::quoted in Core.cpp. */
    private static String quoted(String s) {
        StringBuilder b = new StringBuilder("\"");
        for (char ch : s.toCharArray()) { if (ch == '"' || ch == '\\') b.append('\\'); b.append(ch); }
        return b.append('"').toString();
    }

    /** C++ checks the proposed change against a temporary, account-scoped snapshot. */
    private static synchronized JSONObject nativeRun(File tmpDir, JSONObject state, String payload) throws Exception {
        StringBuilder out = new StringBuilder("BYTEFORCE1\n");
        JSONArray cats = state.optJSONArray("customCategories");
        for (int i = 0; cats != null && i < cats.length(); i++) {
            JSONObject c = cats.getJSONObject(i);
            out.append("C ").append(quoted(c.getString("name"))).append(' ').append(quoted(c.getString("emoji"))).append('\n');
        }
        JSONObject budgets = state.optJSONObject("budgets");
        if (budgets != null) for (Iterator<String> it = budgets.keys(); it.hasNext(); ) { String m = it.next(); out.append("B ").append(m).append(' ').append(budgets.getLong(m)).append('\n'); }
        JSONArray closed = state.optJSONArray("closed");
        for (int i = 0; closed != null && i < closed.length(); i++) out.append("R ").append(closed.getString(i)).append('\n');
        JSONArray ex = state.optJSONArray("expenses");
        for (int i = 0; ex != null && i < ex.length(); i++) {
            JSONObject e = ex.getJSONObject(i);
            out.append("E ").append(e.getLong("amount")).append(' ').append(e.getInt("category")).append(' ')
               .append(e.getString("date")).append(' ').append(quoted(e.optString("note", ""))).append('\n');
        }
        File f = new File(tmpDir, "bf-validate-" + UUID.randomUUID());
        try {
            try (FileOutputStream o = new FileOutputStream(f)) { o.write(out.toString().getBytes(StandardCharsets.UTF_8)); }
            JSONObject s = new JSONObject(new String(NativeCore.initialize(f.getPath().getBytes(StandardCharsets.UTF_8)), StandardCharsets.UTF_8));
            if (!s.has("error"))
                s = new JSONObject(new String(NativeCore.request("update".getBytes(StandardCharsets.UTF_8), payload.getBytes(StandardCharsets.UTF_8)), StandardCharsets.UTF_8));
            return s;
        } finally {
            f.delete();
            new File(f.getPath() + ".tmp").delete();
        }
    }
}
