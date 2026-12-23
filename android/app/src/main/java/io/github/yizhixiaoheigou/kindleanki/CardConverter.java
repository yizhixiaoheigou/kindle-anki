// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import android.annotation.SuppressLint;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Runs cards.js, so the app turns cards into Kindle cards with the browser
 * converter's own code. The WebView is only a JavaScript engine: it is never
 * shown, loads nothing from the network, and gets card text as data.
 */
final class CardConverter implements Sync.Converter {
    private static final int TIMEOUT_SECONDS = 60;
    // An old phone's WebView can be Chrome 52: no newer syntax in these two.
    // apkg.js, which reads .apkg files, has some and is not needed here.
    private static final String[] SCRIPTS = {"convert.js", "cards.js"};

    private final Context context;
    private final Pictures pictures;
    private final Handler main = new Handler(Looper.getMainLooper());
    private WebView web;

    CardConverter(Context context, Pictures pictures) {
        this.context = context.getApplicationContext();
        this.pictures = pictures;
    }

    @Override
    public byte[] media(String name) {
        return pictures.read(name);
    }

    @Override
    public JSONArray convert(JSONArray cards, JSONObject models) throws Exception {
        String scripts = scripts();
        Bridge bridge = new Bridge(pictures, new JSONObject().put("cards", cards).put("models", models).toString());
        main.post(() -> run(scripts, bridge));
        boolean finished = bridge.done.await(TIMEOUT_SECONDS, TimeUnit.SECONDS);
        main.post(this::release);
        if (!finished) {
            throw new IllegalStateException("the cards could not be prepared in time");
        }
        if (bridge.result == null) {
            throw new IllegalStateException("the cards could not be prepared: " + bridge.error);
        }
        return new JSONArray(bridge.result);
    }

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    private void run(String scripts, Bridge bridge) {
        try {
            release();
            web = new WebView(context);
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setBlockNetworkLoads(true);
            web.getSettings().setAllowFileAccess(false);
            web.getSettings().setAllowContentAccess(false);
            web.addJavascriptInterface(bridge, "App");
            web.setWebViewClient(new WebViewClient() {
                private boolean started;

                @Override
                public void onPageFinished(WebView view, String url) {
                    if (!started) {
                        started = true;
                        // Done by the time this answers, unless the WebView
                        // is too old to understand the scripts.
                        view.evaluateJavascript(scripts, value -> bridge.failed("the system WebView is too old"));
                    }
                }

                // Called from Android 8 on; false would end the whole app.
                @Override
                public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                    bridge.failed("the system WebView stopped");
                    return true;
                }
            });
            web.loadDataWithBaseURL(null, "<!doctype html>", "text/html", "utf-8", null);
        } catch (RuntimeException error) {
            // No WebView, or it is being updated right now.
            bridge.failed(String.valueOf(error.getMessage()));
        }
    }

    private void release() {
        if (web != null) {
            web.destroy();
            web = null;
        }
    }

    private String scripts() throws IOException {
        StringBuilder all = new StringBuilder("try{\n");
        for (String name : SCRIPTS) {
            all.append(asset(name)).append("\n;\n");
        }
        return all.append("(function(){var input=JSON.parse(App.input());"
                + "App.output(JSON.stringify(KindleAnkiCards.convertCards(input.cards,input.models,"
                + "function(name){var found=App.picture(name);"
                + "return found==='blocked'?undefined:JSON.parse(found);})));})();\n"
                + "}catch(error){App.failed(String(error));}").toString();
    }

    private String asset(String name) throws IOException {
        try (InputStream in = context.getAssets().open(name)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[16384];
            for (int count = in.read(buffer); count >= 0; count = in.read(buffer)) {
                out.write(buffer, 0, count);
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    /** What the scripts can call. */
    private static final class Bridge {
        final CountDownLatch done = new CountDownLatch(1);
        private final Pictures pictures;
        private final String input;
        volatile String result;
        volatile String error;

        Bridge(Pictures pictures, String input) {
            this.pictures = pictures;
            this.input = input;
        }

        @JavascriptInterface
        public String input() {
            return input;
        }

        /** {name, width, height}, "null" for no such file, or "blocked". */
        @JavascriptInterface
        public String picture(String name) {
            if (!pictures.allowed()) {
                return "blocked";
            }
            Pictures.Picture picture = pictures.find(name);
            if (picture == null) {
                return "null";
            }
            try {
                return new JSONObject().put("name", picture.name)
                        .put("width", picture.width).put("height", picture.height).toString();
            } catch (JSONException impossible) {
                return "null";
            }
        }

        @JavascriptInterface
        public void output(String text) {
            result = text;
            done.countDown();
        }

        @JavascriptInterface
        public void failed(String message) {
            error = message;
            done.countDown();
        }
    }
}
