// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;
import android.util.Log;

import org.json.JSONObject;

import java.io.IOException;

/** Keeps the server reachable while the app is not on screen. */
public final class SyncService extends Service {
    static final String TAG = "KindleAnki";
    private static final String RUNNING = "running";
    private static final String ENTERED = "entered";
    private static final int RUNNING_ID = 1;
    private static final int ENTERED_ID = 2;
    private static final long LONGEST_SYNC_MS = 5 * 60 * 1000;

    private static volatile boolean running;
    private static volatile String error;

    private SyncServer server;
    private SqliteLedger ledger;

    static boolean running() {
        return running;
    }

    /** Why the server could not start, or null. */
    static String error() {
        return error;
    }

    static void start(Context context) {
        Intent intent = new Intent(context, SyncService.class);
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent);
            } else {
                context.startService(intent);
            }
        } catch (IllegalStateException notAllowedNow) {
            // Android refuses this from the background; opening the app helps.
            Log.w(TAG, "cannot start the service", notAllowedNow);
        }
    }

    static void stop(Context context) {
        context.stopService(new Intent(context, SyncService.class));
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        createChannels();
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(RUNNING_ID, runningNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
        } else {
            startForeground(RUNNING_ID, runningNotification());
        }
        App app = App.of(this);
        ledger = new SqliteLedger(this);
        Sync sync = new Sync(new AnkiDroid(this), ledger, new CardConverter(this, app.pictures()),
                app.collection(), this::synced);
        try {
            server = new SyncServer(awake(sync), app.devices(), SyncServer.DEFAULT_PORT);
            server.start();
            error = null;
            running = true;
        } catch (IOException failed) {
            Log.e(TAG, "cannot start the server", failed);
            error = String.valueOf(failed.getMessage());
            stopSelf();
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (server != null) {
            server.stop();
        }
        if (ledger != null) {
            ledger.close();
        }
        super.onDestroy();
    }

    /** The phone must not doze off in the middle of a sync. */
    private SyncServer.Service awake(Sync sync) {
        PowerManager power = (PowerManager) getSystemService(POWER_SERVICE);
        return new SyncServer.Service() {
            @Override
            public JSONObject decks() throws Exception {
                return sync.decks();
            }

            @Override
            public JSONObject sync(JSONObject request, String device) throws Exception {
                PowerManager.WakeLock lock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "KindleAnki:sync");
                lock.acquire(LONGEST_SYNC_MS);
                try {
                    App.of(SyncService.this).pictures().refresh();
                    return sync.sync(request, device);
                } catch (Exception failed) {
                    Log.w(TAG, "sync failed", failed);
                    throw failed;
                } finally {
                    if (lock.isHeld()) {
                        lock.release();
                    }
                }
            }

            @Override
            public byte[] media(String name) throws Exception {
                return sync.media(name);
            }
        };
    }

    private void synced(JSONObject reply) {
        LastSync last = LastSync.of(reply);
        last.save(this);
        if (last.entered > 0) {
            notifyEntered(last.entered);
        }
    }

    private void createChannels() {
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager manager = getSystemService(NotificationManager.class);
            NotificationChannel channel = new NotificationChannel(
                    RUNNING, getString(R.string.channel_running), NotificationManager.IMPORTANCE_MIN);
            channel.setShowBadge(false);
            manager.createNotificationChannel(channel);
            manager.createNotificationChannel(new NotificationChannel(
                    ENTERED, getString(R.string.channel_entered), NotificationManager.IMPORTANCE_LOW));
        }
    }

    private Notification.Builder builder(String channel) {
        Notification.Builder builder = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(this, channel) : new Notification.Builder(this);
        // Separate groups: stacked, a tap would open the app, not the sync.
        return builder.setSmallIcon(R.drawable.ic_notification).setColor(getColor(R.color.seal)).setGroup(channel);
    }

    private Notification runningNotification() {
        PendingIntent open = PendingIntent.getActivity(
                this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        return builder(RUNNING).setContentTitle(getString(R.string.running_title))
                .setContentText(getString(R.string.running_text)).setContentIntent(open).setOngoing(true).build();
    }

    @SuppressLint("NotificationPermission") // Without the permission Android drops it, which is fine.
    private void notifyEntered(int count) {
        PendingIntent sync = PendingIntent.getActivity(
                this, 1, AnkiDroid.syncIntent(), PendingIntent.FLAG_IMMUTABLE);
        Notification notification = builder(ENTERED)
                .setContentTitle(getResources().getQuantityString(R.plurals.entered_title, count, count))
                .setContentText(getString(R.string.entered_text)).setContentIntent(sync).setAutoCancel(true).build();
        ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).notify(ENTERED_ID, notification);
    }
}
