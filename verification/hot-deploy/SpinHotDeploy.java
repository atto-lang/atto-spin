import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import dev.oreslang.compiler.OresCompiler;
import dev.oreslang.runtime.ExecutionProfile;
import dev.oreslang.runtime.HotReloadManager;
import dev.oreslang.runtime.IsolatePolicy;
import org.graalvm.polyglot.PolyglotException;

import java.net.InetSocketAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

// Trusted embedding acceptance harness. Not Spin NativeHttp or ActorRef migration.
// No remotely callable management interface; only the local test controls loading.
public final class SpinHotDeploy {
    private static final String PAGE = "page.atto", SHARED = "shared.atto";
    private static final int MAX_IMAGES = 4;
    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
    private static String source(Path root, String file) throws Exception {
        Path p = root.resolve(file);
        check(Files.isRegularFile(p) && !Files.isSymbolicLink(p), "invalid fixture");
        check(Files.size(p) <= 16_384, "fixture exceeds source budget");
        return Files.readString(p, StandardCharsets.UTF_8);
    }
    // Local serialized operator: stale generation and capacity fail closed.
    // Manager remains the sole serving publication authority.
    private static synchronized HotReloadManager.Generation deploy(
            HotReloadManager manager, String unit, long expected, String code) {
        var current = manager.serving(unit);
        check((current == null ? 0 : current.id()) == expected, "stale deployment");
        check(manager.liveGenerations() < MAX_IMAGES, "retention capacity exhausted");
        return manager.reloadAndStart(unit, code);
    }
    private static void expectBlocked(Runnable operation, String what) {
        try { operation.run(); }
        catch (IllegalStateException expected) { return; }
        throw new AssertionError(what);
    }
    private static HttpRequest request(int port, String path) {
        return HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + path))
                .timeout(Duration.ofSeconds(15)).GET().build();
    }
    private static void verify(HttpResponse<String> response, int value, long generation) {
        check(response.statusCode() == 200, "HTTP status " + response.statusCode());
        check(response.body().equals(Integer.toString(value)), "guest result " + response.body());
        check(response.headers().firstValue("X-Code-Generation").orElse("")
                .equals(Long.toString(generation)), "wrong generation receipt");
    }
    public static void main(String[] args) throws Exception {
        check(args.length == 1, "fixture directory required");
        Path root = Path.of(args[0]);
        String v1 = source(root, "page-v1.atto"), v2 = source(root, "page-v2.atto");
        String bad = source(root, "broken.atto"), shared = source(root, "shared.atto");
        var admitted = new CountDownLatch(1);
        var release = new CountDownLatch(1);
        try (var manager = new HotReloadManager(IsolatePolicy.developer(), ExecutionProfile.serverJit())) {
            var first = deploy(manager, PAGE, 0, v1);
            var stable = deploy(manager, SHARED, 0, shared);
            // Stage without publication, then explicitly abort.
            var staged = manager.load(PAGE, v2);
            check(manager.serving(PAGE) == first && !staged.started(), "stage leaked");
            manager.retire(staged.id());
            check(staged.closed() && manager.serving(PAGE) == first, "abort changed route");

            HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 8);
            var workers = Executors.newFixedThreadPool(2);
            server.setExecutor(workers);
            server.createContext("/", exchange -> {
                try {
                    String path = exchange.getRequestURI().getRawPath();
                    if (!exchange.getRequestMethod().equals("GET") ||
                            !(path.equals("/page") || path.equals("/page/hold") || path.equals("/shared"))) {
                        exchange.sendResponseHeaders(404, -1);
                        return;
                    }
                    // Selection and lease are one runtime transaction. Retain
                    // the pin through writing AND closing the host response.
                    try (var operation = manager.pinServing(path.equals("/shared") ? SHARED : PAGE)) {
                        try {
                            if (path.equals("/page/hold")) {
                                admitted.countDown();
                                check(release.await(15, TimeUnit.SECONDS), "hold timeout");
                            }
                            int value = operation.call("render_version").asInt();
                            byte[] body = Integer.toString(value).getBytes(StandardCharsets.UTF_8);
                            exchange.getResponseHeaders().set("X-Code-Generation",
                                    Long.toString(operation.generation().id()));
                            exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
                            exchange.sendResponseHeaders(200, body.length);
                            try (var out = exchange.getResponseBody()) { out.write(body); }
                        } finally { exchange.close(); }
                    }
                } catch (Exception failure) {
                    // No retry or second status after a possible partial response.
                    exchange.close();
                    throw new java.io.IOException("guest request failed", failure);
                } finally { exchange.close(); }
            });
            server.start();
            int port = server.getAddress().getPort();
            var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
            try {
                verify(client.send(request(port, "/page"), HttpResponse.BodyHandlers.ofString()), 1, first.id());
                var old = client.sendAsync(request(port, "/page/hold"), HttpResponse.BodyHandlers.ofString());
                check(admitted.await(10, TimeUnit.SECONDS), "old request never admitted");

                // Reject a real initialization failure; preserve prior route.
                OresCompiler.validateForIsolate(bad, IsolatePolicy.developer());
                try {
                    deploy(manager, PAGE, first.id(), bad);
                    throw new AssertionError("broken image published");
                } catch (PolyglotException expected) {
                    check(expected.getMessage().contains("outside length 2"), "wrong failure " + expected);
                }
                check(manager.serving(PAGE) == first && manager.liveGenerations() == 2, "failed startup changed state");
                var second = deploy(manager, PAGE, first.id(), v2);
                check(second.id() > first.id() && !second.sha256().equals(first.sha256()), "bad generation identity");
                expectBlocked(() -> manager.retire(first.id()), "retired pinned old request");
                verify(client.send(request(port, "/page"), HttpResponse.BodyHandlers.ofString()), 2, second.id());
                verify(client.send(request(port, "/shared"), HttpResponse.BodyHandlers.ofString()), 99, stable.id());
                release.countDown();
                verify(old.get(15, TimeUnit.SECONDS), 1, first.id());

                // Response completion and operation release can race: bounded
                // wait for the *runtime* to admit retirement, never force close.
                long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
                while (!first.closed()) {
                    try { manager.retire(first.id()); }
                    catch (IllegalStateException busy) {
                        check(System.nanoTime() < deadline, "old generation did not drain");
                        Thread.sleep(10);
                    }
                }
                // Rollback is a fresh load, not resurrection of a retired image.
                var rollback = deploy(manager, PAGE, second.id(), v1);
                check(rollback.id() > second.id() && rollback.sha256().equals(first.sha256()), "rollback identity");
                manager.retire(second.id());
                verify(client.send(request(port, "/page"), HttpResponse.BodyHandlers.ofString()), 1, rollback.id());
                verify(client.send(request(port, "/shared"), HttpResponse.BodyHandlers.ofString()), 99, stable.id());
                check(manager.liveGenerations() == 2, "unexpected retained generation");
                System.out.println("SPIN_HOT_DEPLOY_GUEST_HTTP_PASS");
            } finally {
                release.countDown();
                server.stop(0);
                workers.shutdown();
                check(workers.awaitTermination(10, TimeUnit.SECONDS), "workers not drained");
            }
        }
    }
}
