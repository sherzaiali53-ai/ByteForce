// =====================================================================
//  BYTE FORCE - SecureStore.java: keeps secrets safe on Android
//
//  What it is for:
//    Encrypts the sign-in data and the offline copy with a key from the
//    Android Keystore, so other apps cannot read them. Like the iPhone Keychain.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

package com.byteforce.tracker;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.KeyStore;
import java.security.SecureRandom;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Encrypted storage, the Android version of the iPhone Keychain + protected files.
 * A key that never leaves the Android Keystore encrypts the sign-in session and the
 * offline copy of each account's data (AES-256-GCM).
 */
final class SecureStore {
    private static final String KEY_ALIAS = "byteforce_secure_store";
    private final SharedPreferences prefs;

    SecureStore(Context context) {
        prefs = context.getSharedPreferences("bf_secure", Context.MODE_PRIVATE);
    }

    private SecretKey key() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias(KEY_ALIAS)) return ((KeyStore.SecretKeyEntry) ks.getEntry(KEY_ALIAS, null)).getSecretKey();
        KeyGenerator kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        kg.init(new KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return kg.generateKey();
    }

    byte[] encrypt(byte[] plain) throws Exception {
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, key());
        byte[] iv = c.getIV(), body = c.doFinal(plain);
        byte[] out = new byte[iv.length + 1 + body.length];
        out[0] = (byte) iv.length;
        System.arraycopy(iv, 0, out, 1, iv.length);
        System.arraycopy(body, 0, out, 1 + iv.length, body.length);
        return out;
    }

    byte[] decrypt(byte[] data) throws Exception {
        int n = data[0];
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, data, 1, n));
        return c.doFinal(data, 1 + n, data.length - 1 - n);
    }

    /** Reads a small encrypted JSON value (session, pending password reset). */
    JSONObject read(String name) {
        String v = prefs.getString(name, null);
        if (v == null) return null;
        try { return new JSONObject(new String(decrypt(Base64.decode(v, Base64.NO_WRAP)), StandardCharsets.UTF_8)); }
        catch (Exception e) { return null; }
    }

    /** Writes (or with null removes) a small encrypted JSON value. */
    boolean write(String name, JSONObject value) {
        if (value == null) return prefs.edit().remove(name).commit();
        try { return prefs.edit().putString(name, Base64.encodeToString(encrypt(value.toString().getBytes(StandardCharsets.UTF_8)), Base64.NO_WRAP)).commit(); }
        catch (Exception e) { return false; }
    }

    JSONObject readFile(File f) {
        try { return f.exists() ? new JSONObject(new String(decrypt(Files.readAllBytes(f.toPath())), StandardCharsets.UTF_8)) : null; }
        catch (Exception e) { return null; }
    }

    /** Writes an encrypted file safely: a temporary file first, then a rename. */
    boolean writeFile(File f, JSONObject value) {
        File tmp = new File(f.getPath() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(tmp)) {
            out.write(encrypt(value.toString().getBytes(StandardCharsets.UTF_8)));
            out.getFD().sync();
        } catch (Exception e) { tmp.delete(); return false; }
        return tmp.renameTo(f);
    }

    static String randomUrlSafe(int bytes) {
        byte[] b = new byte[bytes];
        new SecureRandom().nextBytes(b);
        return Base64.encodeToString(b, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
    }
}
