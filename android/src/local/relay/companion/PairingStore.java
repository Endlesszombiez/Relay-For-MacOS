package local.relay.companion;

import android.app.Application;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** The Android Keystore key stays on this phone. The encrypted record contains
 * only routing and pairing material. Direct SMS is deliberately process-local. */
public final class PairingStore extends Application {
    private static final String ALIAS = "relay.pairing.v1";
    private static SharedPreferences prefs;

    private static KeyStore keys() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        return store;
    }

    @Override public void onCreate() {
        super.onCreate();
        prefs = getSharedPreferences("pairing", MODE_PRIVATE);
        if (!prefs.contains("record")) return;
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, keys().getKey(ALIAS, null),
                    new GCMParameterSpec(128, Base64.decode(prefs.getString("iv",""), Base64.NO_WRAP)));
            byte[] data = cipher.doFinal(Base64.decode(prefs.getString("record",""), Base64.NO_WRAP));
            Session.restore(Link.restore(new String(data, StandardCharsets.UTF_8)), prefs.getBoolean("sharing", false));
        } catch (Exception e) {
            Session.status = "Couldn’t unlock the remembered Mac. Scan a fresh code.";
        }
    }

    static void save(Link link) throws Exception {
        KeyGenerator gen = KeyGenerator.getInstance("AES", "AndroidKeyStore");
        gen.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
        SecretKey key = gen.generateKey();
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key);
        byte[] data = cipher.doFinal(link.record().getBytes(StandardCharsets.UTF_8));
        if (!prefs.edit().clear().putString("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
                .putString("record", Base64.encodeToString(data, Base64.NO_WRAP)).commit()) {
            forget();
            throw new IOException();
        }
    }

    static void forget() {
        prefs.edit().clear().commit();
        try { keys().deleteEntry(ALIAS); } catch (Exception ignored) {}
    }

    static void sharing(boolean value) { prefs.edit().putBoolean("sharing", value).apply(); }
    static void messaging(boolean value) { prefs.edit().putBoolean("messaging", value).apply(); }
    static boolean messaging() { return prefs.getBoolean("messaging", false); }
}
