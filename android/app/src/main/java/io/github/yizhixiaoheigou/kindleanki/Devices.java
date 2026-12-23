// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;

/** Paired devices. Only a hash of each token is stored. */
final class Devices {
    static final long CODE_LIFETIME_MS = 10 * 60 * 1000;
    private static final int MAX_WRONG_CODES = 5;

    static final class Device {
        final String key;
        final String name;
        /** Epoch seconds. */
        final long paired;

        Device(String key, String name, long paired) {
            this.key = key;
            this.name = name;
            this.paired = paired;
        }
    }

    private final File file;
    private final SecureRandom random = new SecureRandom();
    private JSONObject devices;
    private String code;
    private long expires;
    private int wrong;

    Devices(File file) {
        this.file = file;
        try (FileInputStream in = new FileInputStream(file)) {
            byte[] saved = new byte[(int) file.length()];
            new DataInputStream(in).readFully(saved);
            devices = new JSONObject(new String(saved, StandardCharsets.UTF_8));
        } catch (IOException | JSONException missing) {
            devices = new JSONObject();
        }
    }

    /** Open a new pairing code: six digits, ten minutes, one device. */
    synchronized String newCode() {
        code = String.format(Locale.ROOT, "%06d", random.nextInt(1_000_000));
        expires = System.nanoTime() / 1_000_000 + CODE_LIFETIME_MS;
        wrong = 0;
        return code;
    }

    /** The code a device can still use, or null. */
    synchronized String openCode() {
        if (code != null && System.nanoTime() / 1_000_000 > expires) {
            code = null;
        }
        return code;
    }

    synchronized String pair(String given, String name) throws Refusal, IOException {
        if (openCode() == null) {
            throw new Refusal(403, "pairing_closed", "open Kindle Anki on the phone to get a pairing code");
        }
        if (!MessageDigest.isEqual(given.getBytes(StandardCharsets.UTF_8), code.getBytes(StandardCharsets.UTF_8))) {
            wrong += 1;
            if (wrong >= MAX_WRONG_CODES) {
                code = null;
            }
            throw new Refusal(403, "wrong_code", "the pairing code does not match");
        }
        byte[] bytes = new byte[24];
        random.nextBytes(bytes);
        String token = hex(bytes);
        String shown = name.trim().isEmpty() ? "Kindle" : name.trim();
        try {
            JSONObject device = new JSONObject();
            device.put("name", shown.length() > 60 ? shown.substring(0, 60) : shown);
            device.put("paired", System.currentTimeMillis() / 1000);
            devices.put(digest(token), device);
        } catch (JSONException impossible) {
            throw new IllegalStateException(impossible);
        }
        save();
        code = null;
        return token;
    }

    /** Which paired device sends this token (its key), or null. */
    synchronized String find(String token) {
        String key = digest(token);
        return devices.has(key) ? key : null;
    }

    synchronized List<Device> list() {
        List<Device> result = new ArrayList<>();
        for (Iterator<String> keys = devices.keys(); keys.hasNext(); ) {
            String key = keys.next();
            JSONObject device = devices.optJSONObject(key);
            if (device != null) {
                result.add(new Device(key, device.optString("name", "Kindle"), device.optLong("paired")));
            }
        }
        return result;
    }

    synchronized void remove(String key) throws IOException {
        Object removed = devices.remove(key);
        if (removed == null) {
            return;
        }
        try {
            save();
        } catch (IOException error) {
            try {
                devices.put(key, removed); // Still in the file, so still paired.
            } catch (JSONException impossible) {
                error.addSuppressed(impossible);
            }
            throw error;
        }
    }

    private void save() throws IOException {
        File temporary = new File(file.getPath() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(temporary)) {
            out.write(devices.toString().getBytes(StandardCharsets.UTF_8));
            out.getFD().sync();
        }
        if (!temporary.renameTo(file)) {
            throw new IOException("cannot save the list of devices");
        }
    }

    private static String digest(String token) {
        try {
            return hex(MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) {
            text.append(Character.forDigit((value >> 4) & 15, 16)).append(Character.forDigit(value & 15, 16));
        }
        return text.toString();
    }
}
