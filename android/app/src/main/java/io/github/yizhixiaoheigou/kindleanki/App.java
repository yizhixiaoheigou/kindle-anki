// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.app.Application;
import android.content.Context;
import android.content.SharedPreferences;

import java.io.File;
import java.util.UUID;

/** What the screen and the service share. */
public final class App extends Application {
    private static final String COLLECTION = "collection";
    private static final String ENABLED = "enabled";

    private Devices devices;
    private Pictures pictures;

    static App of(Context context) {
        return (App) context.getApplicationContext();
    }

    static SharedPreferences settings(Context context) {
        return context.getSharedPreferences("settings", MODE_PRIVATE);
    }

    synchronized Devices devices() {
        if (devices == null) {
            devices = new Devices(new File(getFilesDir(), "devices.json"));
        }
        return devices;
    }

    synchronized Pictures pictures() {
        if (pictures == null) {
            pictures = new Pictures(this);
        }
        return pictures;
    }

    /** Tells a device that this is still the Anki it was paired with. */
    synchronized String collection() {
        SharedPreferences settings = settings(this);
        String id = settings.getString(COLLECTION, null);
        if (id == null) {
            id = UUID.randomUUID().toString().replace("-", "").substring(0, 16);
            settings.edit().putString(COLLECTION, id).apply();
        }
        return id;
    }

    /** Whether the owner wants devices to be able to sync. */
    boolean enabled() {
        return settings(this).getBoolean(ENABLED, false);
    }

    void setEnabled(boolean enabled) {
        settings(this).edit().putBoolean(ENABLED, enabled).apply();
    }
}
