//! The tests/server.atto acceptance contract. Count only executed assertions.
use super::{invalid, json, Result, Value, LIMIT};
use std::{collections::HashSet, thread, time::Duration};
#[path = "http.rs"]
mod http;
#[path = "pooled.rs"]
pub(crate) mod pooled;
use http::{Connection, Response};

const PREFIX: &str = "POST /echo HTTP/1.1\r\nHost: localhost\r\n";
const SENTINEL: &str = "GET /shared HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n";
include!("fixtures.rs");

fn wire(port: u16) -> Result<usize> {
    let mut seen = HashSet::new();
    for (name, data) in fixtures() {
        let response =
            http::exchange(port, data.as_bytes()).map_err(|e| invalid(format!("{name}: {e}")))?;
        let error = response.status == 400
            || (response.status == 501
                && matches!(name, "repeated_te" | "unsupported_transfer_coding"));
        if !seen.insert(name)
            || !error
            || (name != "invalid_chunk_size" && response.header("x-spin").is_some())
        {
            return Err(invalid(format!(
                "unexpected rejection result for {name}: {response:?}"
            )));
        }
    }
    let mut passed = seen.len();
    let post = format!(
        "{PREFIX}Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n3\r\nabc\r\n0\r\n\r\n"
    );
    for (data, expected) in [(SENTINEL, "shared"), (&post, "abc")] {
        let r = http::exchange(port, data.as_bytes())?;
        if r.status != 200 || r.body != expected.as_bytes() {
            return Err(invalid(format!("listener recovery: {r:?}")));
        }
        passed += 1;
    }
    Ok(passed)
}

#[derive(Default)]
pub(super) struct Receipt {
    functional: usize,
    raw: usize,
}
impl Receipt {
    pub(super) fn check(&mut self, ok: bool, label: &str) -> Result<()> {
        if !ok {
            return Err(invalid(format!(
                "functional check {} failed: {label}",
                self.functional + 1
            )));
        }
        self.functional += 1;
        Ok(())
    }
    // Called only after wait() has confirmed successful retirement.
    pub fn finish(mut self, stdout: &[String]) -> Result<Value> {
        self.check(
            stdout == ["0"],
            "expected zero active exchanges after shutdown",
        )?;
        if (self.functional, self.raw) != (126, 25) {
            return Err(invalid(format!(
                "incomplete receipt: {} functional, {} raw",
                self.functional, self.raw
            )));
        }
        Ok(
            json!({"result":"PASS","functional_checks":self.functional,"raw_wire_checks":self.raw,"checks":self.functional+self.raw}),
        )
    }
}

fn req(port: u16, method: &str, path: &str, headers: &str, body: &[u8]) -> Result<Response> {
    if method == "HEAD" {
        return http::head(port, path, headers);
    }
    Connection::open(port)?.request(method, path, headers, body)
}

fn abandoned(r: &Response, head: bool) -> bool {
    r.status == 500
        && (if head {
            r.body.is_empty()
        } else {
            r.body == b"Internal Server Error"
        })
        && r.header("x-spin-responder") == Some("actor")
        && r.header("x-spin-second-hook").is_none()
}

// Eight clients keep issuing new requests as soon as they receive a reply.
// A fresh socket per request exercises admission while prior actors retire.
fn mixed_requests(port: u16) -> Result<Vec<Response>> {
    thread::scope(|scope| -> Result<Vec<Response>> {
        let jobs: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    (0..10)
                        .map(|i| {
                            req(
                                port,
                                "GET",
                                if i % 2 == 0 { "/shared" } else { "/private" },
                                "",
                                b"",
                            )
                        })
                        .collect::<Result<Vec<_>>>()
                })
            })
            .collect();
        let mut all = Vec::new();
        for job in jobs {
            all.extend(job.join().map_err(|_| invalid("client panicked"))??);
        }
        Ok(all)
    })
}

pub(super) fn bursts(port: u16) -> Result<usize> {
    let mut count = 0;
    let mut ids = HashSet::new();
    for round in 0..20 {
        for (i, r) in mixed_requests(port)?.into_iter().enumerate() {
            let (body, mode) = if i % 2 == 0 {
                ("shared", "shared")
            } else {
                ("private", "isolated")
            };
            if r.status != 200
                || r.body != body.as_bytes()
                || r.header("x-actor-mode") != Some(mode)
            {
                return Err(invalid(format!(
                    "round {round} client {} turn {} /{body} status={} body_matches={} actor_mode_matches={}",
                    i / 10, i % 10, r.status, r.body == body.as_bytes(), r.header("x-actor-mode") == Some(mode)
                )));
            }
            if i % 2 == 0
                && !r
                    .header("x-request-id")
                    .is_some_and(|id| id.len() == 36 && ids.insert(id.to_owned()))
            {
                return Err(invalid("missing or duplicate shared request ID"));
            }
            count += 1;
        }
        thread::sleep(Duration::from_millis(50));
    }
    let stop = req(port, "GET", "/__stop", "", b"")?;
    if stop.status != 200 || stop.body != b"stopping" {
        return Err(invalid("burst stop failed"));
    }
    Ok(count)
}

pub(super) fn burst_receipt(count: usize, stdout: &[String]) -> Result<Value> {
    if count != 1600 || stdout != ["0"] {
        return Err(invalid("incomplete burst or unretired exchanges"));
    }
    Ok(
        json!({"fixture":"server.atto","profile":"burst","replies":count,"active":0,"result":"PASS"}),
    )
}

pub(super) fn exercise(port: u16) -> Result<Receipt> {
    let mut results = Receipt::default();
    let get = |path: &str| req(port, "GET", path, "", b"");
    let call = |method: &str, path: &str, headers: &str| req(port, method, path, headers, b"");
    let post = |path: &str, body: &[u8]| req(port, "POST", path, "", body);
    let mut check = |ok, label: &str| results.check(ok, label);
    let r = get("/shared")?;
    check(
        r.status == 200 && r.body == b"shared" && r.header("x-actor-mode") == Some("shared"),
        "shared actor",
    )?;
    check(
        r.header("x-spin") == Some("test")
            && r.header("x-request-id").is_some_and(|v| v.len() == 36),
        "middleware and request ID",
    )?;
    check(
        r.header("x-spin-second-hook") == Some("yes"),
        "second middleware hook",
    )?;
    let r = get("/private")?;
    check(
        r.status == 200 && r.body == b"private" && r.header("x-actor-mode") == Some("isolated"),
        "isolated actor",
    )?;
    check(
        post("/echo", b"private-body")?.body == b"private-body",
        "echo and Future flattening",
    )?;
    let binary = (0..=255).collect::<Vec<u8>>();
    check(post("/binary", &binary)?.body == binary, "binary streaming")?;
    check(
        call("GET", "/users/a%2Fb?q=a+b", "Cookie: session=abc\r\n")?.body == b"a/b|a b|abc",
        "query and cookies",
    )?;
    check(get("/files/a%2Fb/c")?.body == b"a/b|c", "encoded slash")?;
    for path in ["/shared/", "/shared//", "/missing"] {
        check(get(path)?.status == 404, path)?;
    }
    let routes = [
        ("GET", "/missing", "spin.404"),
        ("POST", "/shared", "spin.405"),
        ("OPTIONS", "/shared", "spin.204"),
    ];
    for (method, path, outcome) in routes {
        check(
            call(method, path, "")?.header("x-route-outcome") == Some(outcome),
            outcome,
        )?;
    }
    for (method, path, _) in routes {
        check(
            call(method, path, "")?.header("x-spin-responder") == Some("actor"),
            "framework response ownership",
        )?;
    }
    for value in ["first", "second", "first"] {
        let r = call(
            "GET",
            &format!("/users/alice?q={value}"),
            &format!("Cookie: session={value}\r\n"),
        )?;
        check(
            r.body == format!("alice|{value}|{value}").as_bytes(),
            "per-request query and cookie isolation",
        )?;
    }
    for i in 0..40 {
        let path = format!("/users/user{i}?q=q");
        check(
            call("GET", &path, "Cookie: session=v\r\n")?.body == format!("user{i}|q|v").as_bytes(),
            &path,
        )?;
    }
    check(
        get("/shared")?.status == 200,
        "literal after dynamic routes",
    )?;
    check(
        call("GET", "/shared", "X-Fail: yes\r\n")?.status == 500,
        "middleware failure",
    )?;
    check(get("/shared")?.status == 200, "middleware recovery")?;
    const STOP: &str = "X-Stop-Without-Response: yes\r\n";
    const MOVED: &str = "X-Respond-And-Continue: yes\r\n";
    check(
        abandoned(&call("GET", "/shared", STOP)?, false),
        "abandoned middleware",
    )?;
    check(
        call("GET", "/missing", STOP)?.status == 500,
        "abandoned unmatched route",
    )?;
    for (method, path) in [
        ("GET", "/shared"),
        ("GET", "/missing"),
        ("POST", "/shared"),
        ("OPTIONS", "/shared"),
        ("GET", "/auth"),
    ] {
        let r = call(method, path, MOVED)?;
        check(
            r.status == 403
                && r.body == b"middleware response"
                && r.header("x-spin-responder") != Some("actor")
                && r.header("x-spin-second-hook").is_none(),
            &format!("terminal transfer {method} {path}"),
        )?;
    }
    for method in ["POST", "OPTIONS", "HEAD"] {
        check(
            abandoned(&call(method, "/shared", STOP)?, method == "HEAD"),
            method,
        )?;
    }
    {
        let mut c = Connection::open(port)?;
        check(
            c.request("GET", "/shared", MOVED, b"")?.status == 403,
            "terminal transfer on keepalive",
        )?;
        check(
            c.request("GET", "/shared", "", b"")?.status == 200,
            "keepalive after transfer",
        )?;
    }
    check(get("/shared")?.status == 200, "supervisor recovery")?;
    let r = post("/shared", b"")?;
    check(
        r.status == 405 && r.header("allow") == Some("GET, HEAD, OPTIONS"),
        "method not allowed",
    )?;
    let r = call("HEAD", "/shared", "")?;
    check(
        r.status == 200 && r.body.is_empty() && r.header("content-length") == Some("6"),
        "HEAD suppression",
    )?;
    let r = call("OPTIONS", "/shared", "Origin: https://example.test\r\n")?;
    check(
        r.status == 204
            && r.header("allow") == Some("GET, HEAD, OPTIONS")
            && r.header("access-control-allow-origin") == Some("https://example.test"),
        "OPTIONS",
    )?;
    let denied = get("/auth")?;
    let allowed = call("GET", "/auth", "Authorization: Bearer test\r\n")?;
    check(
        denied.status == 401
            && denied.header("x-spin-second-hook").is_none()
            && allowed.status == 200
            && allowed.header("x-spin-second-hook") == Some("yes"),
        "auth hook ordering",
    )?;
    check(
        get("/stream")?.body == b"data: one\n\ndata: two\n\n",
        "response streaming",
    )?;
    check(
        call("HEAD", "/stream", "")?.body.is_empty(),
        "HEAD stream suppression",
    )?;
    check(
        post("/echo", &[b'x'; 2048])?.status == 413,
        "fixed-length body bound",
    )?;
    let chunks = format!(
        "258\r\n{}\r\n258\r\n{}\r\n0\r\n\r\n",
        "a".repeat(600),
        "b".repeat(600)
    );
    check(
        req(
            port,
            "POST",
            "/echo",
            "Transfer-Encoding: chunked\r\n",
            chunks.as_bytes(),
        )?
        .status
            == 413,
        "chunked body bound",
    )?;
    check(get("/users/%C0%AF")?.status == 400, "invalid UTF-8 path")?;
    for path in [
        "/users/..",
        "/users/%2e%2e",
        "/users/.%2E",
        "/files/a/%2E%2E/b",
        "/./shared",
        "/shared/%2e",
    ] {
        let r = get(path)?;
        check(
            r.status == 400 && r.header("x-spin").is_none() && r.header("x-actor-mode").is_none(),
            path,
        )?;
    }
    check(
        call("GET", "/users/...?q=q", "Cookie: session=v\r\n")?.body == b"...|q|v",
        "three dots",
    )?;
    let raw = wire(port)?;
    for (path, status) in [
        ("/crash", 500),
        ("/startup-failure", 500),
        ("/timeout", 504),
    ] {
        check(get(path)?.status == status, path)?;
    }
    {
        let mut c = Connection::open(port)?;
        for path in ["/shared", "/private", "/shared"] {
            check(
                c.request("GET", path, "", b"")?.status == 200,
                "keepalive across actor kinds",
            )?;
        }
    }
    let responses = mixed_requests(port)?;
    let failures: Vec<_> = responses
        .iter()
        .enumerate()
        .filter(|(_, response)| response.status != 200)
        .map(|(i, r)| {
            (
                i / 10,
                i % 10,
                if i % 2 == 0 { "/shared" } else { "/private" },
                r.status,
                String::from_utf8_lossy(&r.body[..r.body.len().min(96)]).into_owned(),
            )
        })
        .collect();
    check(
        responses.len() == 80 && failures.is_empty(),
        &format!(
            "80 concurrent requests, failures (worker, turn, route, status, body) {failures:?}"
        ),
    )?;
    // Each client alternates /shared and /private. Only SharedReply
    // publishes its request ID, so every even reply must supply a fresh one.
    let ids: HashSet<_> = responses
        .iter()
        .step_by(2)
        .filter_map(|r| r.header("x-request-id"))
        .collect();
    check(
        ids.len() == 40 && ids.iter().all(|s| s.len() == 36),
        "unique request IDs",
    )?;
    // Start the overload window after all 16 requests have been sent.
    // Spawning a client thread does not establish that it has written anything.
    {
        let mut held = (0..16)
            .map(|_| Connection::open(port))
            .collect::<Result<Vec<_>>>()?;
        for conn in &mut held {
            conn.send("GET", "/timeout", "", b"")?;
        }
        thread::sleep(Duration::from_millis(200));
        let overflow = get("/shared")?.status;
        let statuses = held
            .iter_mut()
            .map(|c| c.response("GET", "/timeout").map(|r| r.status))
            .collect::<Result<Vec<_>>>()?;
        check(
            overflow == 503,
            &format!("bounded overload, status {overflow}, held {statuses:?}"),
        )?;
        check(
            statuses == [504; 16],
            &format!("deadline releases every slot, held {statuses:?}"),
        )?;
    }
    check(get("/shared")?.status == 200, "recovery after overload")?;
    for _ in 0..16 {
        check(get("/linger")?.status == 200, "response before actor end")?;
    }
    check(
        get("/shared")?.status == 503,
        "live actors retain admission",
    )?;
    thread::sleep(Duration::from_millis(2100));
    check(
        get("/shared")?.status == 200,
        "deadline retires lingering actors",
    )?;
    http::abandon(port)?;
    check(get("/shared")?.status == 200, "disconnect recovery")?;
    check(get("/linger")?.status == 200, "live actor before shutdown")?;
    check(get("/__stop")?.status == 200, "graceful stop")?;
    results.raw = raw;
    Ok(results)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bursts_require_all_replies_and_zero_active() {
        assert!(burst_receipt(1599, &["0".into()]).is_err());
        assert!(burst_receipt(1600, &["1".into()]).is_err());
        assert!(burst_receipt(1600, &[]).is_err());
        assert!(burst_receipt(1600, &["0".into(), "0".into()]).is_err());
        assert_eq!(burst_receipt(1600, &["0".into()]).unwrap()["replies"], 1600);
    }
    #[test]
    fn receipt_requires_all_groups_and_retirement() {
        for (functional, raw, line) in [
            (124, 25, "0"),
            (125, 24, "0"),
            (125, 25, "1"),
            (126, 25, "0"),
        ] {
            assert!(Receipt { functional, raw }
                .finish(&[line.to_owned()])
                .is_err());
        }
        assert_eq!(fixtures().len(), 23);
    }
}
