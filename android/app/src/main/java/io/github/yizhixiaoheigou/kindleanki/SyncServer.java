// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
package io.github.yizhixiaoheigou.kindleanki;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * HTTP on port 8768; the protocol is docs/SYNC_PROTOCOL.md. The service does
 * the work, so this file knows nothing about AnkiDroid.
 */
final class SyncServer {
    static final int PROTOCOL = 1;
    static final int DEFAULT_PORT = 8768;
    private static final int MAX_BODY_BYTES = 8 * 1024 * 1024;
    private static final int MAX_HEAD_BYTES = 16 * 1024;
    /** For a whole request, however slowly it trickles in. */
    private static final int REQUEST_TIMEOUT_MS = 60_000;
    // One sync at a time: two devices must not interleave their reviews. For
    // the whole app, because one can still be running when the owner switches
    // the server off and on again.
    private static final Object SYNC = new Object();

    interface Service {
        JSONObject decks() throws Exception;

        /** @param device which paired device asks */
        JSONObject sync(JSONObject request, String device) throws Exception;

        /** An image named in the last sync, or null. */
        byte[] media(String name) throws Exception;
    }

    private static final class Request {
        String method;
        String path;
        final Map<String, String> headers = new HashMap<>();
        InputStream body;
    }

    /** What a client sends, within the time for one request. */
    private static final class Timed extends InputStream {
        private final Socket client;
        private final InputStream in;
        private final long end = System.nanoTime() + REQUEST_TIMEOUT_MS * 1_000_000L;

        Timed(Socket client) throws IOException {
            this.client = client;
            in = client.getInputStream();
        }

        @Override
        public int read() throws IOException {
            byte[] one = new byte[1];
            return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
        }

        @Override
        public int read(byte[] buffer, int offset, int length) throws IOException {
            long left = (end - System.nanoTime()) / 1_000_000;
            if (left <= 0) {
                throw new IOException("the request takes too long");
            }
            client.setSoTimeout((int) left);
            return in.read(buffer, offset, length);
        }
    }

    private final Service service;
    private final Devices devices;
    private final ServerSocket socket;
    private final ExecutorService workers = new ThreadPoolExecutor(
            0, 8, 30, TimeUnit.SECONDS, new SynchronousQueue<>(), task -> {
                Thread thread = new Thread(task, "kindle-anki-request");
                thread.setDaemon(true);
                return thread;
            });

    SyncServer(Service service, Devices devices, int port) throws IOException {
        this.service = service;
        this.devices = devices;
        socket = new ServerSocket();
        socket.setReuseAddress(true);
        socket.bind(new InetSocketAddress(port));
    }

    int port() {
        return socket.getLocalPort();
    }

    void start() {
        Thread thread = new Thread(this::accept, "kindle-anki-server");
        thread.setDaemon(true);
        thread.start();
    }

    void stop() {
        try {
            socket.close();
        } catch (IOException ignored) {
            // It no longer listens either way.
        }
        workers.shutdown();
    }

    private void accept() {
        while (!socket.isClosed()) {
            Socket client;
            try {
                client = socket.accept();
            } catch (IOException error) {
                if (socket.isClosed()) {
                    return;
                }
                try {
                    Thread.sleep(200);
                } catch (InterruptedException stopped) {
                    return;
                }
                continue;
            }
            try {
                workers.execute(() -> serve(client));
            } catch (RejectedExecutionException busy) {
                close(client);
            }
        }
    }

    private void serve(Socket client) {
        try {
            InputStream in = new BufferedInputStream(new Timed(client));
            OutputStream out = client.getOutputStream();
            try {
                answer(readHead(in), out);
            } catch (Refusal refusal) {
                sendError(out, refusal.status, refusal.code, refusal.getMessage());
            } catch (IOException lost) {
                throw lost;
            } catch (Exception | OutOfMemoryError | StackOverflowError error) {
                // A device must get an answer, not a dropped line. The errors:
                // a huge or endlessly nested request must not end the app.
                sendError(out, 500, "failed", String.valueOf(error.getMessage()));
            }
            // Let the device read the reply before the connection goes away.
            client.shutdownOutput();
        } catch (IOException ignored) {
            // The device went away; it sends its reviews again next time.
        } finally {
            close(client);
        }
    }

    private void answer(Request request, OutputStream out) throws Exception {
        String path = request.path;
        if (request.method.equals("GET")) {
            if (path.equals("/v1/info")) {
                sendJson(out, 200, new JSONObject().put("app", "kindle-anki-sync").put("protocol", PROTOCOL));
                return;
            }
            requireToken(request);
            if (path.equals("/v1/decks")) {
                sendJson(out, 200, ours(() -> {
                    synchronized (SYNC) {
                        return service.decks();
                    }
                }));
            } else if (path.startsWith("/v1/media/")) {
                byte[] image = ours(() -> service.media(path.substring("/v1/media/".length())));
                if (image == null) {
                    throw new Refusal(404, "not_found", "no such image in the last sync");
                }
                send(out, 200, "application/octet-stream", image);
            } else {
                throw new Refusal(404, "not_found", "unknown address");
            }
        } else if (request.method.equals("POST") && path.equals("/v1/pair")) {
            JSONObject body = readBody(request);
            String token = ours(() -> devices.pair(body.optString("code").trim(), body.optString("name")));
            sendJson(out, 200, new JSONObject().put("token", token).put("protocol", PROTOCOL));
        } else if (request.method.equals("POST") && path.equals("/v1/sync")) {
            String device = requireToken(request);
            JSONObject body = readBody(request);
            if (body.optInt("protocol") != PROTOCOL) {
                throw new Refusal(400, "protocol", "update Kindle Anki on the device or on the phone");
            }
            sendJson(out, 200, ours(() -> {
                synchronized (SYNC) {
                    return service.sync(body, device);
                }
            }));
        } else {
            throw new Refusal(404, "not_found", "unknown address");
        }
    }

    /** Our own trouble with files must not pass for a lost connection. */
    private static <T> T ours(Callable<T> work) throws Exception {
        try {
            return work.call();
        } catch (IOException error) {
            throw new IllegalStateException(error.getMessage(), error);
        }
    }

    private String requireToken(Request request) throws Refusal {
        String header = request.headers.get("authorization");
        String device = header == null || !header.startsWith("Bearer ")
                ? null : devices.find(header.substring(7).trim());
        if (device == null) {
            throw new Refusal(401, "not_paired", "pair this device first");
        }
        return device;
    }

    private static Request readHead(InputStream in) throws IOException, Refusal {
        ByteArrayOutputStream head = new ByteArrayOutputStream();
        int newlines = 0;
        while (newlines < 2) {
            int value = in.read();
            if (value < 0) {
                throw new IOException("no request");
            }
            if (head.size() >= MAX_HEAD_BYTES) {
                throw new Refusal(431, "bad_request", "headers are too large");
            }
            head.write(value);
            if (value == '\n') {
                newlines += 1;
            } else if (value != '\r') {
                newlines = 0;
            }
        }
        String[] lines = new String(head.toByteArray(), StandardCharsets.ISO_8859_1).split("\r?\n");
        String[] first = lines[0].split(" ");
        if (first.length != 3 || !first[2].startsWith("HTTP/1.")) {
            throw new Refusal(400, "bad_request", "not an HTTP request");
        }
        Request request = new Request();
        request.method = first[0];
        int query = first[1].indexOf('?');
        request.path = query < 0 ? first[1] : first[1].substring(0, query);
        for (int index = 1; index < lines.length; index++) {
            int colon = lines[index].indexOf(':');
            if (colon > 0) {
                request.headers.put(
                        lines[index].substring(0, colon).trim().toLowerCase(Locale.ROOT),
                        lines[index].substring(colon + 1).trim());
            }
        }
        request.body = in;
        return request;
    }

    private static JSONObject readBody(Request request) throws IOException, Refusal {
        // JSON only: other websites cannot send that type here unasked.
        String type = request.headers.get("content-type");
        if (type == null || !type.split(";")[0].trim().equalsIgnoreCase("application/json")) {
            throw new Refusal(415, "bad_request", "send application/json");
        }
        int length;
        try {
            length = Integer.parseInt(String.valueOf(request.headers.get("content-length")));
        } catch (NumberFormatException missing) {
            throw new Refusal(411, "bad_request", "content-length required");
        }
        if (length < 0 || length > MAX_BODY_BYTES) {
            throw new Refusal(413, "too_large", "request is too large");
        }
        byte[] body = new byte[length];
        for (int offset = 0; offset < length; ) {
            int count = request.body.read(body, offset, length - offset);
            if (count < 0) {
                throw new IOException("request cut short");
            }
            offset += count;
        }
        try {
            return new JSONObject(new String(body, StandardCharsets.UTF_8));
        } catch (JSONException error) {
            throw new Refusal(400, "bad_request", "send a JSON object");
        }
    }

    private static void sendError(OutputStream out, int status, String code, String message) throws IOException {
        JSONObject reply = new JSONObject();
        try {
            reply.put("error", code);
            reply.put("message", message.length() > 300 ? message.substring(0, 300) : message);
        } catch (JSONException impossible) {
            throw new IllegalStateException(impossible);
        }
        sendJson(out, status, reply);
    }

    private static void sendJson(OutputStream out, int status, JSONObject reply) throws IOException {
        send(out, status, "application/json; charset=utf-8", reply.toString().getBytes(StandardCharsets.UTF_8));
    }

    private static void send(OutputStream out, int status, String type, byte[] body) throws IOException {
        String head = "HTTP/1.1 " + status + (status == 200 ? " OK" : " Refused") + "\r\n"
                + "Content-Type: " + type + "\r\n"
                + "Content-Length: " + body.length + "\r\n"
                + "X-Content-Type-Options: nosniff\r\n"
                + "Connection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.ISO_8859_1));
        out.write(body);
        out.flush();
    }

    private static void close(Socket client) {
        try {
            client.close();
        } catch (IOException ignored) {
            // Already closed.
        }
    }
}
