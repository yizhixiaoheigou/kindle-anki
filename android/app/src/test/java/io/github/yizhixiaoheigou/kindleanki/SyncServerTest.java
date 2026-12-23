package io.github.yizhixiaoheigou.kindleanki;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.Socket;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

public class SyncServerTest {
    @Rule
    public final TemporaryFolder folder = new TemporaryFolder();

    private FakeAnki anki;
    private Devices devices;
    private SyncServer server;
    private int status;
    private byte[] raw;

    @Before
    public void setUp() throws Exception {
        anki = new FakeAnki();
        anki.deck(1, "Law");
        anki.card(10, 1, Anki.QUEUE_REVIEW, 100);
        devices = new Devices(new File(folder.getRoot(), "devices.json"));
        server = new SyncServer(new Sync(anki, new FakeAnki.Memory(), FakeAnki.converter(), "mine", reply -> { }),
                devices, 0);
        server.start();
    }

    @After
    public void tearDown() {
        server.stop();
    }

    private JSONObject call(String path, String body, String token) throws Exception {
        return call(path, body, token, "application/json");
    }

    private JSONObject call(String path, String body, String token, String type) throws Exception {
        HttpURLConnection connection = (HttpURLConnection)
                new URL("http://127.0.0.1:" + server.port() + path).openConnection();
        connection.setReadTimeout(10_000);
        if (token != null) {
            connection.setRequestProperty("Authorization", "Bearer " + token);
        }
        if (body != null) {
            connection.setDoOutput(true);
            connection.setRequestProperty("Content-Type", type);
            connection.getOutputStream().write(body.getBytes(StandardCharsets.UTF_8));
        }
        status = connection.getResponseCode();
        try (InputStream in = status == 200 ? connection.getInputStream() : connection.getErrorStream()) {
            raw = in.readAllBytes();
        }
        return connection.getContentType().startsWith("application/json")
                ? new JSONObject(new String(raw, StandardCharsets.UTF_8)) : null;
    }

    private String pair() throws Exception {
        JSONObject reply = call("/v1/pair", "{\"code\":\"" + devices.newCode() + "\",\"name\":\"我的 Kindle\"}", null);
        assertEquals(200, status);
        return reply.getString("token");
    }

    @Test
    public void pairsOnceAndKeepsOnlyAHash() throws Exception {
        assertEquals("kindle-anki-sync", call("/v1/info", null, null).getString("app"));
        assertEquals("pairing_closed", call("/v1/pair", "{\"code\":\"000000\"}", null).getString("error"));
        String token = pair();
        assertNull(devices.openCode());
        assertEquals("我的 Kindle", devices.list().get(0).name);
        assertEquals("mine", call("/v1/decks", null, token).getString("collection"));
        String saved = new String(Files.readAllBytes(new File(folder.getRoot(), "devices.json").toPath()),
                StandardCharsets.UTF_8);
        assertFalse(saved.contains(token));
        assertTrue(new Devices(new File(folder.getRoot(), "devices.json")).find(token) != null);
        devices.remove(devices.list().get(0).key);
        assertEquals("not_paired", call("/v1/decks", null, token).getString("error"));
        assertEquals(401, status);
    }

    @Test
    public void wrongCodesCloseThePairing() throws Exception {
        String code = devices.newCode();
        String wrong = code.equals("123456") ? "654321" : "123456";
        for (int attempt = 0; attempt < 5; attempt++) {
            assertEquals("wrong_code", call("/v1/pair", "{\"code\":\"" + wrong + "\"}", null).getString("error"));
        }
        assertEquals("pairing_closed", call("/v1/pair", "{\"code\":\"" + code + "\"}", null).getString("error"));
    }

    @Test
    public void syncsAndServesPictures() throws Exception {
        String token = pair();
        JSONObject reply = call("/v1/sync", "{\"protocol\":1,\"collection\":\"mine\",\"decks\":[\"1\"],\"reviews\":"
                + "[{\"uid\":\"a\",\"card\":\"10\",\"rating\":3,\"at\":\"1000\",\"base\":\"0\"}]}", token);
        assertEquals(200, status);
        assertEquals("applied", reply.getJSONArray("results").getJSONObject(0).getString("result"));
        call("/v1/media/a.png", null, token);
        assertArrayEquals(new byte[]{1, 2, 3}, raw);
        assertEquals("not_found", call("/v1/media/..%2Fdevices.json", null, token).getString("error"));
        assertEquals("not_paired", call("/v1/media/a.png", null, null).getString("error"));
    }

    @Test
    public void refusesUnusableRequests() throws Exception {
        String token = pair();
        assertEquals("protocol", call("/v1/sync", "{\"protocol\":9}", token).getString("error"));
        assertEquals("bad_request", call("/v1/sync", "[1]", token).getString("error"));
        call("/v1/sync", "{\"protocol\":1}", token, "text/plain");
        assertEquals(415, status);
        assertEquals("not_paired", call("/v1/sync", "{}", null).getString("error"));
        assertEquals("not_found", call("/other", null, token).getString("error"));
        assertEquals(400, rawStatus("nonsense\r\n\r\n"));
        assertEquals(431, rawStatus("GET /v1/info HTTP/1.1\r\nX: " + "a".repeat(20_000) + "\r\n\r\n"));
        assertEquals(413, rawStatus("POST /v1/pair HTTP/1.1\r\nContent-Type: application/json\r\n"
                + "Content-Length: 99999999\r\n\r\n"));
        assertNotNull(call("/v1/info", null, null));
    }

    @Test
    public void survivesEndlesslyNestedJson() throws Exception {
        String deep = "{\"a\":" + "[".repeat(3_000_000);
        call("/v1/pair", deep, null);
        assertTrue("status " + status, status == 500 || status == 400);
        assertNotNull(call("/v1/info", null, null));
    }

    @Test
    public void troubleOfOurOwnIsAnswered() throws Exception {
        String token = pair();
        Service failing = new Service();
        SyncServer other = new SyncServer(failing, devices, 0);
        other.start();
        SyncServer first = server;
        server = other;
        try {
            assertEquals("failed", call("/v1/sync", "{\"protocol\":1}", token).getString("error"));
            assertEquals(500, status);
            assertEquals(devices.find(token), failing.device);
        } finally {
            other.stop();
            server = first;
        }
    }

    private static final class Service implements SyncServer.Service {
        String device;

        @Override
        public JSONObject decks() {
            return new JSONObject();
        }

        @Override
        public JSONObject sync(JSONObject request, String device) throws IOException {
            this.device = device;
            throw new IOException("disk full");
        }

        @Override
        public byte[] media(String name) {
            return null;
        }
    }

    private int rawStatus(String request) throws Exception {
        try (Socket socket = new Socket("127.0.0.1", server.port())) {
            OutputStream out = socket.getOutputStream();
            out.write(request.getBytes(StandardCharsets.ISO_8859_1));
            out.flush();
            byte[] head = new byte[12];
            int count = socket.getInputStream().readNBytes(head, 0, 12);
            return Integer.parseInt(new String(head, 0, count, StandardCharsets.ISO_8859_1).substring(9));
        }
    }
}
