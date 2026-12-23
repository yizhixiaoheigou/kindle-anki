// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.provider.Settings;
import android.text.format.DateUtils;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;

import java.io.IOException;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The app's only screen. */
public final class MainActivity extends Activity {
    private static final int ASK_ANKIDROID = 1;
    private static final int ASK_NOTIFICATIONS = 2;
    private static final int PICK_FOLDER = 3;
    private static final long REFRESH_MS = 1500;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService background = Executors.newSingleThreadExecutor();
    private final Runnable refresh = new Runnable() {
        @Override
        public void run() {
            show();
            handler.postDelayed(this, REFRESH_MS);
        }
    };

    private App app;
    private Switch enabled;
    /** Why AnkiDroid cannot be read; null when it can, or before the check. */
    private String problem;
    private boolean denied;
    private String devicesShown;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        app = App.of(this);
        setContentView(R.layout.main);
        keepClearOfSystemBars();
        enabled = findViewById(R.id.enabled);
        enabled.setOnClickListener(view -> setEnabled(enabled.isChecked()));
        findViewById(R.id.pair).setOnClickListener(view -> {
            app.devices().newCode();
            show();
        });
        findViewById(R.id.ankiweb).setOnClickListener(view -> open(AnkiDroid.syncIntent()));
        findViewById(R.id.battery).setOnClickListener(view -> openAppSettings());
        findViewById(R.id.pictures_button).setOnClickListener(view -> pickFolder());
        findViewById(R.id.setup_button).setOnClickListener(view -> setUp());
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (app.enabled() && !SyncService.running()) {
            SyncService.start(this);
        }
        checkAnkiDroid();
        handler.post(refresh);
    }

    @Override
    protected void onPause() {
        handler.removeCallbacks(refresh);
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        background.shutdown();
        super.onDestroy();
    }

    private void keepClearOfSystemBars() {
        if (Build.VERSION.SDK_INT < 30) {
            return; // The window does not reach under the bars there.
        }
        findViewById(R.id.scroll).setOnApplyWindowInsetsListener((view, insets) -> {
            Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return WindowInsets.CONSUMED;
        });
    }

    // -- setting up -------------------------------------------------------

    private void checkAnkiDroid() {
        if (!AnkiDroid.installed(this) || !AnkiDroid.permitted(this)) {
            return;
        }
        background.execute(() -> {
            String found = new AnkiDroid(this).problem();
            handler.post(() -> {
                problem = found;
                show();
            });
        });
    }

    private void setUp() {
        if (!AnkiDroid.installed(this)) {
            open(new Intent(Intent.ACTION_VIEW, Uri.parse("https://ankidroid.org/")));
        } else if (!AnkiDroid.permitted(this)) {
            if (denied) {
                openAppSettings();
            } else {
                requestPermissions(new String[]{AnkiDroid.PERMISSION}, ASK_ANKIDROID);
            }
        } else {
            Intent launch = getPackageManager().getLaunchIntentForPackage(AnkiDroid.PACKAGE);
            if (launch != null) {
                open(launch);
            }
        }
    }

    @Override
    public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        if (request == ASK_ANKIDROID && results.length > 0) {
            denied = results[0] != PackageManager.PERMISSION_GRANTED
                    && !shouldShowRequestPermissionRationale(AnkiDroid.PERMISSION);
            checkAnkiDroid();
            show();
        }
    }

    private void setEnabled(boolean on) {
        app.setEnabled(on);
        if (on) {
            if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                    != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, ASK_NOTIFICATIONS);
            }
            SyncService.start(this);
        } else {
            SyncService.stop(this);
        }
        show();
    }

    // -- pictures ---------------------------------------------------------

    private void pickFolder() {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
        if (Build.VERSION.SDK_INT >= 26) {
            intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, DocumentsContract.buildDocumentUri(
                    "com.android.externalstorage.documents", "primary:AnkiDroid"));
        }
        try {
            startActivityForResult(intent, PICK_FOLDER);
        } catch (ActivityNotFoundException none) {
            say(getString(R.string.pictures_wrong));
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        if (request == PICK_FOLDER && result == RESULT_OK && data != null && data.getData() != null) {
            if (!app.pictures().choose(data.getData())) {
                say(getString(R.string.pictures_wrong));
            }
            show();
        }
    }

    // -- what is on screen ------------------------------------------------

    private void show() {
        boolean ready = showSetup();
        findViewById(R.id.main).setVisibility(ready ? View.VISIBLE : View.GONE);
        if (!ready) {
            return;
        }
        boolean on = app.enabled();
        String failure = SyncService.error();
        enabled.setChecked(on);
        TextView status = findViewById(R.id.enabled_text);
        if (on && failure != null) {
            status.setText(getString(R.string.switch_failed, failure));
        } else {
            status.setText(on ? R.string.switch_on : R.string.switch_off);
        }
        findViewById(R.id.connect).setVisibility(on && failure == null ? View.VISIBLE : View.GONE);

        String address = Lan.address();
        TextView addressView = findViewById(R.id.address);
        addressView.setVisibility(address == null ? View.GONE : View.VISIBLE);
        setText(addressView, address);
        ((TextView) findViewById(R.id.address_text)).setText(
                address == null ? R.string.address_none : R.string.address_text);
        String code = app.devices().openCode();
        findViewById(R.id.code_box).setVisibility(code == null ? View.GONE : View.VISIBLE);
        setText(findViewById(R.id.code), code);
        showDevices();
        showLastSync();
    }

    /** True when AnkiDroid is there and may be used. */
    private boolean showSetup() {
        int title;
        CharSequence text;
        int button;
        if (!AnkiDroid.installed(this)) {
            title = R.string.need_ankidroid_title;
            text = getText(R.string.need_ankidroid_text);
            button = R.string.need_ankidroid_button;
        } else if (!AnkiDroid.permitted(this)) {
            title = R.string.need_permission_title;
            text = getText(denied ? R.string.need_permission_denied : R.string.need_permission_text);
            button = denied ? R.string.need_permission_settings : R.string.need_permission_button;
        } else if (problem != null) {
            title = R.string.need_open_title;
            text = getString(R.string.need_open_text, problem);
            button = R.string.need_open_button;
        } else {
            findViewById(R.id.setup).setVisibility(View.GONE);
            return true;
        }
        findViewById(R.id.setup).setVisibility(View.VISIBLE);
        ((TextView) findViewById(R.id.setup_title)).setText(title);
        ((TextView) findViewById(R.id.setup_text)).setText(text);
        ((Button) findViewById(R.id.setup_button)).setText(button);
        return false;
    }

    private void showDevices() {
        List<Devices.Device> devices = app.devices().list();
        StringBuilder keys = new StringBuilder();
        for (Devices.Device device : devices) {
            keys.append(device.key).append(' ');
        }
        if (keys.toString().equals(devicesShown)) {
            return;
        }
        devicesShown = keys.toString();
        LinearLayout list = findViewById(R.id.devices);
        list.removeAllViews();
        list.setVisibility(devices.isEmpty() ? View.GONE : View.VISIBLE);
        if (devices.isEmpty()) {
            return;
        }
        TextView heading = new TextView(this, null, 0, R.style.Body);
        heading.setText(R.string.devices_title);
        list.addView(heading);
        for (Devices.Device device : devices) {
            LinearLayout row = new LinearLayout(this);
            row.setGravity(Gravity.CENTER_VERTICAL);
            TextView name = new TextView(this, null, 0, R.style.Device);
            // A Kindle paired twice is there twice; the date tells them apart.
            name.setText(getString(R.string.device_paired, device.name, DateUtils.formatDateTime(
                    this, device.paired * 1000, DateUtils.FORMAT_SHOW_DATE | DateUtils.FORMAT_SHOW_TIME
                            | DateUtils.FORMAT_ABBREV_ALL)));
            row.addView(name, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
            Button remove = new Button(this, null, android.R.attr.borderlessButtonStyle);
            remove.setAllCaps(false);
            remove.setText(R.string.device_remove);
            remove.setTextColor(getColor(R.color.seal));
            remove.setOnClickListener(view -> remove(device));
            row.addView(remove);
            list.addView(row);
        }
    }

    private void remove(Devices.Device device) {
        new AlertDialog.Builder(this)
                .setMessage(getString(R.string.device_remove_question, device.name))
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.device_remove, (dialog, which) -> {
                    try {
                        app.devices().remove(device.key);
                    } catch (IOException error) {
                        Log.e(SyncService.TAG, "cannot remove a device", error);
                        say(getString(R.string.device_remove_failed));
                    }
                    show();
                }).show();
    }

    private void showLastSync() {
        LastSync last = LastSync.load(this);
        String text = getString(R.string.last_never);
        if (last.at > 0) {
            String when = DateUtils.formatDateTime(this, last.at,
                    DateUtils.FORMAT_SHOW_DATE | DateUtils.FORMAT_SHOW_TIME | DateUtils.FORMAT_ABBREV_ALL);
            text = getString(R.string.last_text, when, last.entered, last.cards);
            if (last.skipped > 0) {
                text += "\n" + getString(R.string.last_skipped, last.skipped);
            }
        }
        setText(findViewById(R.id.last), text);
        boolean allowed = app.pictures().allowed();
        String pictures = getString(allowed ? R.string.pictures_on : R.string.pictures_off);
        if (!allowed && last.pictures > 0) {
            pictures = getString(R.string.pictures_waiting, last.pictures) + "\n\n" + pictures;
        }
        setText(findViewById(R.id.pictures), pictures);
        findViewById(R.id.pictures_button).setVisibility(allowed ? View.GONE : View.VISIBLE);
    }

    /** Leaves an unchanged text alone, so a selection in it survives. */
    private static void setText(TextView view, String text) {
        String wanted = text == null ? "" : text;
        if (!wanted.contentEquals(view.getText())) {
            view.setText(wanted);
        }
    }

    private void openAppSettings() {
        open(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", getPackageName(), null)));
    }

    private void open(Intent intent) {
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException | SecurityException error) {
            say(String.valueOf(error.getMessage()));
        }
    }

    private void say(String text) {
        new AlertDialog.Builder(this).setMessage(text).setPositiveButton(R.string.ok, null).show();
    }
}
