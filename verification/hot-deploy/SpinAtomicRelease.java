import com.sun.net.httpserver.HttpServer;
import dev.oreslang.runtime.ExecutionProfile;
import dev.oreslang.runtime.HotReloadManager;
import dev.oreslang.runtime.IsolatePolicy;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.http.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.time.Duration;
import java.util.*;
import java.util.concurrent.*;

// Trusted host-only release orchestration. No NativeHttp actor dispatch,
// actor-state migration, external control endpoint or arbitrary guest tasks.
public final class SpinAtomicRelease {
    private static final String A = "render.atto", B = "policy.atto";
    private static void check(boolean ok, String why) {
        if (!ok) throw new AssertionError(why);
    }
    private static void blocked(Runnable r, String reason, String why) {
        try { r.run(); } catch (IllegalStateException expected) {
            check(reason.equals(expected.getMessage()), why + ": wrong denial: " + expected.getMessage());
            return;
        }
        throw new AssertionError(why);
    }
    private static final class Release {
        final long id;
        final HotReloadManager manager;
        int leases;
        Release(long id, HotReloadManager manager) {
            this.id = id; this.manager = manager;
        }
    }
    private static final class Registry implements AutoCloseable {
        // Only the trusted operator serializes staging/retirement. Admission
        // uses a distinct monitor, so a candidate init cannot stall old calls.
        final Object operator = new Object();
        final Map<Long, Release> live = new LinkedHashMap<>();
        Release serving;
        long sequence;
        boolean closed;
        long deploy(long expected, String a, String b, int version) {
            synchronized (operator) {
                synchronized (this) {
                    if (closed || (serving == null ? 0 : serving.id) != expected)
                        throw new IllegalStateException("stale release");
                    if (live.size() >= 3 || sequence == Long.MAX_VALUE)
                        throw new IllegalStateException("release capacity exhausted");
                }
                var manager = new HotReloadManager(IsolatePolicy.developer(), ExecutionProfile.serverJit());
                boolean committed = false;
                try {
                    manager.reloadAndStart(A, a);
                    manager.reloadAndStart(B, b);
                    // Both actual guest units must initialize and pass a scalar
                    // ABI smoke before any public release pointer changes.
                    try (var pa = manager.pinServing(A); var pb = manager.pinServing(B)) {
                        if (pa.call("render_version").asInt() != version
                                || pb.call("render_version").asInt() != version)
                            throw new IllegalStateException("release version mismatch");
                    }
                    synchronized (this) {
                        if (closed || (serving == null ? 0 : serving.id) != expected)
                            throw new IllegalStateException("stale staged release");
                        var next = new Release(++sequence, manager);
                        live.put(next.id, next);
                        serving = next;
                        committed = true;
                        return next.id;
                    }
                } finally {
                    if (!committed) manager.close();
                }
            }
        }
        synchronized Lease pin() {
            if (closed || serving == null) throw new IllegalStateException("no release");
            var r = serving;
            if (r.leases == Integer.MAX_VALUE) throw new IllegalStateException("lease capacity");
            var a = r.manager.pinServing(A);
            try {
                var b = r.manager.pinServing(B);
                try {
                    var result = new Lease(this, r, a, b);
                    r.leases++;
                    return result;
                } catch (RuntimeException | Error e) { b.close(); throw e; }
            } catch (RuntimeException | Error e) { a.close(); throw e; }
        }
        synchronized void drop(Release r) {
            check(r.leases > 0 && live.get(r.id) == r, "invalid lease settlement");
            r.leases--;
        }
        void retire(long id) {
            synchronized (operator) {
                final Release r;
                synchronized (this) {
                    r = live.get(id);
                    if (r == null || r == serving || r.leases != 0)
                        throw new IllegalStateException("release not idle or still serving");
                }
                // No new lease can select a non-serving release.
                r.manager.close();
                synchronized (this) { live.remove(id, r); }
            }
        }
        synchronized int liveCount() { return live.size(); }
        @Override public void close() {
            synchronized (operator) {
                List<Release> pending;
                synchronized (this) {
                    if (live.values().stream().anyMatch(r -> r.leases != 0))
                        throw new IllegalStateException("release leases still active");
                    closed = true;
                    serving = null;
                    pending = List.copyOf(live.values());
                }
                for (var r : pending) {
                    r.manager.close();
                    synchronized (this) { live.remove(r.id, r); }
                }
            }
        }
    }
    private static final class Lease implements AutoCloseable {
        final Registry owner;
        final Release release;
        final HotReloadManager.ServingOperation a, b;
        boolean closed;
        Lease(Registry owner, Release release, HotReloadManager.ServingOperation a,
                HotReloadManager.ServingOperation b) {
            this.owner = owner; this.release = release; this.a = a; this.b = b;
        }
        synchronized String invoke() {
            if (closed) throw new IllegalStateException("closed lease");
            return a.call("render_version").asInt() + ":" + b.call("render_version").asInt();
        }
        @Override public synchronized void close() {
            if (closed) return;
            // Keep the logical lease live until both runtime pins settle.
            try { a.close(); } finally { b.close(); }
            closed = true;
            owner.drop(release);
        }
    }
    private static void retireEventually(Registry registry, long id) throws InterruptedException {
        long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
        while (true) {
            try { registry.retire(id); return; }
            catch (IllegalStateException busy) {
                check(System.nanoTime() < until, "release did not drain: " + id);
                Thread.sleep(10);
            }
        }
    }
    // The held request spans staging, negative probes, publication and rollback.
    // Normal HTTP requests keep their independent deadline.
    private static final int HOLD_SECONDS = Integer.getInteger("spin.test.holdSeconds", 15);

    private static HttpRequest request(int port, String route) {
        return HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + route))
                .timeout(Duration.ofSeconds(route.equals("/hold") ? HOLD_SECONDS : 15)).GET().build();
    }
    private static void verify(HttpResponse<String> response, long release, int version) {
        check(response.statusCode() == 200, "bad status");
        check(response.body().equals(version + ":" + version), "mixed release " + response.body());
        check(response.headers().firstValue("X-Spin-Release").orElse("").equals(Long.toString(release)),
                "wrong release identity");
    }
    private static String fixture(Path root, String name) throws Exception {
        Path p = root.resolve(name);
        check(Files.isRegularFile(p) && !Files.isSymbolicLink(p) && Files.size(p) <= 16384, "bad fixture");
        return Files.readString(p, StandardCharsets.UTF_8);
    }
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]);
        String v1 = fixture(root, "page-v1.atto"), v2 = fixture(root, "page-v2.atto");
        String broken = fixture(root, "broken.atto");
        var entered = new CountDownLatch(1);
        var proceed = new CountDownLatch(1);
        try (var registry = new Registry()) {
            long one = registry.deploy(0, v1, v1, 1);
            var workers = Executors.newFixedThreadPool(4);
            var server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 16);
            server.setExecutor(workers);
            server.createContext("/", exchange -> {
                try (var lease = registry.pin()) {
                    try {
                        if (exchange.getRequestURI().getRawPath().equals("/hold")) {
                            entered.countDown();
                            check(proceed.await(HOLD_SECONDS, TimeUnit.SECONDS), "hold timeout");
                        }
                        byte[] body = lease.invoke().getBytes(StandardCharsets.UTF_8);
                        exchange.getResponseHeaders().set("X-Spin-Release", Long.toString(lease.release.id));
                        exchange.sendResponseHeaders(200, body.length);
                        try (var out = exchange.getResponseBody()) { out.write(body); }
                    } finally { exchange.close(); }
                } catch (Exception e) {
                    exchange.close();
                    throw new java.io.IOException("release request failed", e);
                } finally { exchange.close(); }
            });
            server.start();
            int port = server.getAddress().getPort();
            var client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
            try {
                verify(client.send(request(port, "/"), HttpResponse.BodyHandlers.ofString()), one, 1);
                var old = client.sendAsync(request(port, "/hold"), HttpResponse.BodyHandlers.ofString());
                check(entered.await(10, TimeUnit.SECONDS), "old request not pinned");
                // Second module startup failure after first initialized: no partial release.
                try {
                    registry.deploy(one, v2, broken, 2);
                    throw new AssertionError("failed release published");
                } catch (org.graalvm.polyglot.PolyglotException expected) {
                    check(expected.getMessage().contains("outside length 2"), "wrong failure");
                }
                check(registry.liveCount() == 1, "failed release retained");
                verify(client.send(request(port, "/"), HttpResponse.BodyHandlers.ofString()), one, 1);
                blocked(() -> registry.deploy(one, v2, v1, 2), "release version mismatch", "mixed candidate published");
                long two = registry.deploy(one, v2, v2, 2);
                blocked(() -> registry.retire(one), "release not idle or still serving", "premature old release retirement");
                blocked(() -> registry.deploy(one, v1, v1, 1), "stale release", "stale deployment accepted");
                for (int i = 0; i < 16; i++)
                    verify(client.send(request(port, "/"), HttpResponse.BodyHandlers.ofString()), two, 2);
                // Roll back while the original request is still pinned. The old
                // release and fresh rollback have identical content but distinct IDs.
                long three = registry.deploy(two, v1, v1, 1);
                check(three > two && two > one, "rollback reused identity");
                check(registry.liveCount() == 3, "missing retained releases");
                blocked(() -> registry.retire(one), "release not idle or still serving", "rollback retired pinned original");
                blocked(() -> registry.deploy(three, v2, v2, 2), "release capacity exhausted", "retention cap bypassed");
                check(registry.liveCount() == 3, "failed capacity check changed release count");
                verify(client.send(request(port, "/"), HttpResponse.BodyHandlers.ofString()), three, 1);
                proceed.countDown();
                verify(old.get(15, TimeUnit.SECONDS), one, 1);
                retireEventually(registry, one);
                retireEventually(registry, two);
                check(registry.liveCount() == 1, "retirement leak");
                // Repeated publication with independent guest HTTP requests.
                // Keep each prior release pinned explicitly across publication.
                long current = three;
                for (int round = 0; round < 4; round++) {
                    int previousVersion = round % 2 == 0 ? 1 : 2;
                    int version = 3 - previousVersion;
                    String nextSource = version == 1 ? v1 : v2;
                    long previous = current;
                    try (var prior = registry.pin()) {
                        current = registry.deploy(previous, nextSource, nextSource, version);
                        check(current > previous, "nonmonotonic generation");
                        blocked(() -> registry.retire(previous), "release not idle or still serving", "retired retained lease");
                        check(prior.invoke().equals(previousVersion + ":" + previousVersion),
                                "old lease switched generation");
                        var a = client.sendAsync(request(port, "/"), HttpResponse.BodyHandlers.ofString());
                        var b = client.sendAsync(request(port, "/"), HttpResponse.BodyHandlers.ofString());
                        verify(a.get(15, TimeUnit.SECONDS), current, version);
                        verify(b.get(15, TimeUnit.SECONDS), current, version);
                    }
                    retireEventually(registry, previous);
                    check(registry.liveCount() == 1, "repeated retirement leak");
                }
                System.out.println("SPIN_ATOMIC_RELEASE_GUEST_PASS units=2 new_requests=16 rollback=1 repeated_cycles=4 capacity_reject=1");
            } finally {
                proceed.countDown();
                server.stop(0);
                workers.shutdown();
                check(workers.awaitTermination(10, TimeUnit.SECONDS), "workers not drained");
            }
        }
    }
}
