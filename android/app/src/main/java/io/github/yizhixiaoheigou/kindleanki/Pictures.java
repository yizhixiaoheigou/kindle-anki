// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.UriPermission;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/**
 * The cards' pictures. AnkiDroid gives other apps the cards but not their
 * files, so the owner picks AnkiDroid's folder once. That is possible when
 * AnkiDroid keeps it in shared storage, not when Android hides it.
 */
final class Pictures {
    static final int MAX_SIDE = 1200;
    private static final String KEY = "media_folder";
    private static final String MEDIA = "collection.media";

    static final class Picture {
        String name;
        int width;
        int height;
        Uri uri;
    }

    private final ContentResolver resolver;
    private final SharedPreferences settings;
    private final Map<String, Picture> bySource = new HashMap<>();
    private final Map<String, Picture> byName = new HashMap<>();

    Pictures(Context context) {
        resolver = context.getContentResolver();
        settings = App.settings(context);
    }

    /** Forget sizes and names, so changed files are noticed. */
    synchronized void refresh() {
        bySource.clear();
    }

    boolean allowed() {
        Uri folder = folder();
        if (folder == null) {
            return false;
        }
        for (UriPermission permission : resolver.getPersistedUriPermissions()) {
            if (permission.isReadPermission() && folder.toString().startsWith(permission.getUri().toString())) {
                return true;
            }
        }
        return false;
    }

    /** Remember a folder the owner picked; false when it is not AnkiDroid's. */
    boolean choose(Uri tree) {
        String id = DocumentsContract.getTreeDocumentId(tree);
        String media = id.endsWith(MEDIA) ? id : id + (id.endsWith(":") ? "" : "/") + MEDIA;
        Uri folder = DocumentsContract.buildDocumentUriUsingTree(tree, media);
        try (Cursor cursor = resolver.query(folder, new String[]{Document.COLUMN_MIME_TYPE}, null, null, null)) {
            if (cursor == null || !cursor.moveToFirst() || !Document.MIME_TYPE_DIR.equals(cursor.getString(0))) {
                return false;
            }
        } catch (RuntimeException missing) {
            return false;
        }
        resolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION);
        settings.edit().putString(KEY, folder.toString()).apply();
        refresh();
        return true;
    }

    private Uri folder() {
        String saved = settings.getString(KEY, null);
        return saved == null ? null : Uri.parse(saved);
    }

    synchronized Picture find(String source) {
        if (bySource.containsKey(source)) {
            return bySource.get(source);
        }
        Picture picture = lookUp(source);
        bySource.put(source, picture);
        if (picture != null) {
            byName.put(picture.name, picture);
        }
        return picture;
    }

    private Picture lookUp(String source) {
        Uri folder = folder();
        if (folder == null || source.isEmpty() || source.equals(".") || source.equals("..")
                || source.indexOf('/') >= 0 || source.indexOf('\\') >= 0) {
            return null;
        }
        Picture picture = new Picture();
        picture.uri = DocumentsContract.buildDocumentUriUsingTree(
                folder, DocumentsContract.getDocumentId(folder) + "/" + source);
        long size;
        long modified;
        String[] columns = {Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED};
        try (Cursor cursor = resolver.query(picture.uri, columns, null, null, null)) {
            if (cursor == null || !cursor.moveToFirst()) {
                return null;
            }
            size = cursor.getLong(0);
            modified = cursor.getLong(1);
        } catch (RuntimeException missing) {
            return null;
        }
        BitmapFactory.Options bounds = bounds(picture.uri);
        picture.width = bounds.outWidth > 0 ? bounds.outWidth : 600;
        picture.height = bounds.outHeight > 0 ? bounds.outHeight : 400;
        // The name changes with the file, so the device can cache by name.
        int dot = source.lastIndexOf('.');
        String suffix = dot < 0 ? "" : source.substring(dot).toLowerCase(Locale.ROOT);
        picture.name = digest(source + "|" + modified + "|" + size)
                + (suffix.matches("\\.[a-z0-9]{1,5}") ? suffix : "");
        return picture;
    }

    private BitmapFactory.Options bounds(Uri uri) {
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        try (InputStream in = resolver.openInputStream(uri)) {
            BitmapFactory.decodeStream(in, null, options);
        } catch (IOException | RuntimeException unreadable) {
            options.outWidth = -1;
        }
        return options;
    }

    /** An image named in the last sync; nothing else is readable. */
    byte[] read(String name) {
        Picture picture;
        synchronized (this) {
            picture = byName.get(name);
        }
        if (picture == null) {
            return null;
        }
        try {
            boolean plain = name.endsWith(".png") || name.endsWith(".jpg")
                    || name.endsWith(".jpeg") || name.endsWith(".gif");
            int longSide = Math.max(picture.width, picture.height);
            if (!plain || longSide > MAX_SIDE) {
                byte[] scaled = scaled(picture, longSide);
                if (scaled != null) {
                    return scaled;
                }
            }
            return bytes(picture.uri);
        } catch (IOException | RuntimeException unreadable) {
            return null;
        }
    }

    /** Large or unusual images become screen-sized JPEG or PNG. */
    private byte[] scaled(Picture picture, int longSide) throws IOException {
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inSampleSize = 1;
        while (longSide / (options.inSampleSize * 2) >= MAX_SIDE) {
            options.inSampleSize *= 2;
        }
        Bitmap image;
        try (InputStream in = resolver.openInputStream(picture.uri)) {
            image = BitmapFactory.decodeStream(in, null, options);
        }
        if (image == null) {
            return null;
        }
        int side = Math.max(image.getWidth(), image.getHeight());
        if (side > MAX_SIDE) {
            image = Bitmap.createScaledBitmap(image,
                    Math.max(1, image.getWidth() * MAX_SIDE / side),
                    Math.max(1, image.getHeight() * MAX_SIDE / side), true);
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        if (image.hasAlpha()) {
            image.compress(Bitmap.CompressFormat.PNG, 100, out);
        } else {
            image.compress(Bitmap.CompressFormat.JPEG, 85, out);
        }
        return out.toByteArray();
    }

    private byte[] bytes(Uri uri) throws IOException {
        try (InputStream in = resolver.openInputStream(uri)) {
            if (in == null) {
                throw new IOException("cannot open the image");
            }
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[16384];
            for (int count = in.read(buffer); count >= 0; count = in.read(buffer)) {
                out.write(buffer, 0, count);
            }
            return out.toByteArray();
        }
    }

    private static String digest(String text) {
        try {
            byte[] hash = MessageDigest.getInstance("SHA-1").digest(text.getBytes(StandardCharsets.UTF_8));
            return Devices.hex(hash).substring(0, 20);
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }
}
