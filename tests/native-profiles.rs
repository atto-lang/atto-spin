//! Black-box checks for precompiled Spin server, render and profiled concurrent guests.
//! cargo build --locked --manifest-path tests/native-profiles/Cargo.toml
//! native-profiles {server|burst|render|concurrent} /absolute/path/to/guest [guest arguments...]
#[path = "native-profiles/server.rs"]
mod server;
use serde_json::{json, Value};
use std::env;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::TcpStream;
use std::path::Path;
use std::process::{Child, Command, ExitCode, Stdio};
use std::sync::{mpsc, Barrier};
use std::thread;
use std::time::{Duration, Instant};

type Result<T> = io::Result<T>;
const COUNT: usize = 32;
const LIMIT: usize = 64 * 1024;

fn invalid(message: impl Into<String>) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message.into())
}

#[derive(Clone, Copy, Debug)]
enum Case {
    Page(&'static str, usize),
    Profile(&'static str),
    Stop,
}

impl Case {
    fn path(self) -> String {
        match self {
            Self::Page(mode, index) => {
                let route = if mode == "shared" {
                    "/page/shared"
                } else {
                    "/page"
                };
                // The exact UTF-8 form encoding of: INDEX <script>&"' é😀中 &amp;
                format!("{route}?name={index}+%3Cscript%3E%26%22%27+%C3%A9%F0%9F%98%80%E4%B8%AD+%26amp%3B")
            }
            Self::Profile(mode) => format!("/{mode}"),
            Self::Stop => "/__stop".to_owned(),
        }
    }

    fn expected(self) -> String {
        match self {
            Self::Page(_, index) => format!(
                "<!doctype html><html><head><title>Spin SSR</title></head><body><main><h1>Hello from AttoLang</h1><p>{index} &lt;script&gt;&amp;&quot;&#39; é😀中 &amp;amp;</p></main></body></html>"
            ),
            Self::Profile(_) => "ok\n".to_owned(),
            Self::Stop => "stop".to_owned(),
        }
    }

    fn verify(self, response: &[u8]) -> Result<()> {
        let boundary = response
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .ok_or_else(|| invalid("missing HTTP header terminator"))?;
        let mut lines = std::str::from_utf8(&response[..boundary])
            .map_err(|_| invalid("invalid HTTP header bytes"))?
            .split("\r\n");
        let status = lines.next().unwrap_or_default();
        if !status.starts_with("HTTP/1.1 200 ") {
            return Err(invalid(format!("unexpected HTTP status {status:?}")));
        }
        let mut headers = Vec::new();
        for line in lines {
            let (key, value) = line
                .split_once(':')
                .ok_or_else(|| invalid("malformed HTTP field"))?;
            headers.push((key, value.trim()));
        }
        let require = |key: &str, expected: Option<&str>| -> Result<()> {
            let mut values = headers
                .iter()
                .filter(|(k, _)| k.eq_ignore_ascii_case(key))
                .map(|(_, v)| *v);
            if values.next() != expected || values.next().is_some() {
                return Err(invalid(format!("expected unique {key} = {expected:?}")));
            }
            Ok(())
        };
        require("Transfer-Encoding", None)?;
        let expected = self.expected();
        require("Content-Length", Some(&expected.len().to_string()))?;
        let mode = match self {
            Self::Page(m, _) | Self::Profile(m) => Some(m),
            Self::Stop => None,
        };
        require("X-Actor-Mode", mode)?;
        if matches!(self, Self::Page(..)) {
            require("Content-Type", Some("text/html; charset=utf-8"))?;
            require("X-Content-Type-Options", Some("nosniff"))?;
        }
        if &response[boundary + 4..] != expected.as_bytes() {
            return Err(invalid("response bytes or request identity differ"));
        }
        Ok(())
    }

    fn request(self, port: u16) -> Result<()> {
        let timeout = Duration::from_secs(if matches!(self, Self::Page(..)) {
            10
        } else {
            8
        });
        let deadline = Instant::now() + timeout;
        let mut socket = TcpStream::connect_timeout(&([127, 0, 0, 1], port).into(), timeout)?;
        socket.set_write_timeout(Some(timeout))?;
        socket.set_read_timeout(Some(Duration::from_millis(50)))?;
        let profile = if matches!(self, Self::Page(..)) {
            ""
        } else {
            "X-Profile: yes\r\n"
        };
        write!(
            socket,
            "GET {} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n{profile}Connection: close\r\n\r\n",
            self.path()
        )?;
        let mut wire = Vec::new();
        let mut buf = [0; 4096];
        loop {
            let read = socket.read(&mut buf);
            if Instant::now() > deadline {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "HTTP deadline elapsed",
                ));
            }
            let n = match read {
                Err(e)
                    if matches!(
                        e.kind(),
                        io::ErrorKind::WouldBlock
                            | io::ErrorKind::TimedOut
                            | io::ErrorKind::Interrupted
                    ) =>
                {
                    continue
                }
                other => other?,
            };
            if n == 0 {
                break;
            }
            if wire.len() + n > LIMIT {
                return Err(invalid("oversized HTTP response"));
            }
            wire.extend_from_slice(&buf[..n]);
        }
        self.verify(&wire)
    }
}

fn exercise(port: u16, render: bool) -> Result<()> {
    let workers = if render { 8 } else { 12 };
    let start = Barrier::new(workers);
    thread::scope(|scope| {
        let mut joins = Vec::new();
        for i in 0..workers {
            let start = &start;
            joins.push(scope.spawn(move || -> Result<()> {
                start.wait();
                for n in (i..COUNT).step_by(workers) {
                    let mode = if n % 2 == 0 { "shared" } else { "isolated" };
                    let case = if render {
                        Case::Page(mode, n / 2)
                    } else {
                        Case::Profile(mode)
                    };
                    case.request(port)
                        .map_err(|error| invalid(format!("{case:?}, request {n}: {error}")))?;
                }
                Ok(())
            }));
        }
        for join in joins {
            join.join()
                .map_err(|_| invalid("request thread panicked"))??;
        }
        Ok(())
    })
}

fn concurrent_receipt(lines: &[String]) -> Result<Value> {
    let mut routed = 0;
    let mut start = None;
    for (n, line) in lines.iter().enumerate() {
        if line.starts_with('{') {
            let event: Value = serde_json::from_str(line)
                .map_err(|e| invalid(format!("invalid telemetry at line {}: {e}", n + 1)))?;
            if event["name"] == "routing.dispatch" {
                routed += 1;
            }
        }
        if line == "SERVER_COUNTERS" && start.replace(n + 1).is_some() {
            return Err(invalid("duplicate counters"));
        }
    }
    if routed != COUNT {
        return Err(invalid(format!(
            "expected {COUNT} routing samples, got {routed}"
        )));
    }
    let start = start.ok_or_else(|| invalid("missing SERVER_COUNTERS"))?;
    let mut counters = [0usize; 5];
    for (n, v) in counters.iter_mut().enumerate() {
        *v = lines
            .get(start + n)
            .ok_or_else(|| invalid("missing counter"))?
            .parse()
            .map_err(|_| invalid(format!("invalid counter {n}")))?;
    }
    let [accepted, rejected, completed, active, peak] = counters;
    if [accepted, rejected, completed, active] != [COUNT + 1, 0, COUNT + 1, 0]
        || !(2..=accepted).contains(&peak)
    {
        return Err(invalid(format!(
            "inconsistent retirement or missing overlap: {counters:?}"
        )));
    }
    Ok(
        json!({"fixture":"profiled-concurrent-server.atto","shared":16,"isolated":16,
        "accepted":accepted,"completed":completed,"active":active,"peak_active":peak,
        "routing_samples":routed,"result":"PASS"}),
    )
}

struct Guest(Child);

impl Guest {
    fn running(&mut self) -> Result<()> {
        if let Some(status) = self.0.try_wait()? {
            return Err(invalid(format!("guest exited early: {status}")));
        }
        Ok(())
    }

    fn wait(&mut self, limit: u64) -> Result<std::process::ExitStatus> {
        let end = Instant::now() + Duration::from_secs(limit);
        loop {
            if let Some(code) = self.0.try_wait()? {
                return Ok(code);
            }
            if Instant::now() >= end {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    format!("guest did not exit in {limit}s"),
                ));
            }
            thread::sleep(Duration::from_millis(10));
        }
    }

    fn terminate(&mut self) -> Result<()> {
        if self.0.try_wait()?.is_some() {
            return Ok(());
        }
        // render.atto is intentionally open-ended. Terminating this owned
        // process is cleanup, not a graceful-retirement assertion.
        #[cfg(unix)]
        if Command::new("kill")
            .args(["-TERM", &self.0.id().to_string()])
            .status()
            .is_ok_and(|s| s.success())
            && self.wait(5).is_ok()
        {
            return Ok(());
        }
        if self.0.try_wait()?.is_none() {
            self.0.kill()?;
        }
        self.wait(5).map(|_| ())
    }
}

impl Drop for Guest {
    fn drop(&mut self) {
        if let Err(e) = self.terminate() {
            eprintln!("guest cleanup failed: {e}");
        }
    }
}

// Match the shell profiles. Only the first line can include JVM startup.
fn startup_seconds(mode: &str, value: Option<&std::ffi::OsStr>) -> Result<u64> {
    let Some(value) = value else {
        return Ok(match mode {
            "render" => 30,
            "server" | "burst" => 15,
            _ => 20,
        });
    };
    value
        .to_str()
        .filter(|s| (1..=4).contains(&s.len()) && !s.starts_with('0'))
        .filter(|s| s.bytes().all(|b| b.is_ascii_digit()))
        .and_then(|s| s.parse().ok())
        .ok_or_else(|| invalid("SPIN_GUEST_STARTUP_SECONDS must be an integer from 1 to 9999"))
}

fn run() -> Result<()> {
    let mut args = env::args_os().skip(1);
    let usage = || {
        invalid("usage: native-profiles {server|burst|render|concurrent} /absolute/guest [guest arguments...]")
    };
    let mode = args.next().ok_or_else(usage)?;
    let mode = match mode.to_str() {
        Some(name @ ("server" | "burst" | "render" | "concurrent")) => name,
        _ => return Err(usage()),
    };
    let render = mode == "render";
    let server = matches!(mode, "server" | "burst");
    let path = args.next().ok_or_else(usage)?;
    if !Path::new(&path).is_absolute() {
        return Err(usage());
    }
    let startup = startup_seconds(mode, env::var_os("SPIN_GUEST_STARTUP_SECONDS").as_deref())?;
    let mut guest = Guest(
        Command::new(path)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()?,
    );
    let stdout = guest.0.stdout.take().unwrap();
    // The concurrent guest emits many JSON events before exit. Drain its
    // pipe during the HTTP checks, bound total output and require EOF.
    let (tx, rx) = mpsc::channel();
    let reader = thread::spawn(move || -> Result<()> {
        let mut input = BufReader::new(stdout);
        let mut total = 0;
        for _ in 0..4096 {
            let mut line = String::new();
            let n = (&mut input).take((LIMIT + 1) as u64).read_line(&mut line)?;
            if n == 0 {
                return Ok(());
            }
            total += n;
            if n > LIMIT || total > 4 * 1024 * 1024 {
                return Err(invalid("guest stdout exceeded limit"));
            }
            if tx.send(line.trim().to_owned()).is_err() {
                return Ok(());
            }
        }
        Err(invalid("too many guest output lines"))
    });
    let receive = |seconds| {
        rx.recv_timeout(Duration::from_secs(seconds))
            .map_err(|e| invalid(format!("guest readiness: {e}")))
    };
    if render && receive(startup)? != "SPIN_RENDER_READY" {
        return Err(invalid("missing SPIN_RENDER_READY"));
    }
    if server && receive(startup)? != "true" {
        return Err(invalid("builder must reject a second build"));
    }
    let port_wait = match mode {
        "render" => 5,
        "concurrent" => startup,
        _ => 20,
    };
    let port = receive(port_wait)?
        .parse::<u16>()
        .ok()
        .filter(|p| *p != 0)
        .ok_or_else(|| invalid("missing or invalid listener port"))?;
    guest.running()?;
    let mut receipt = None;
    let mut bursts = None;
    if mode == "burst" {
        bursts = Some(server::bursts(port)?);
    } else if server {
        receipt = Some(server::exercise(port)?);
    } else {
        exercise(port, render)?;
        guest.running()?;
        if render {
            guest.terminate()?;
        } else {
            Case::Stop.request(port)?;
        }
    }
    if !render {
        let status = guest.wait(12)?;
        if let Some(receipt) = receipt.as_mut() {
            receipt.check(status.success(), &format!("guest retirement: {status}"))?;
        } else if !status.success() {
            return Err(invalid(format!("guest retirement: {status}")));
        }
    }
    let end = Instant::now() + Duration::from_secs(2);
    while !reader.is_finished() {
        if Instant::now() >= end {
            return Err(invalid("guest stdout did not close"));
        }
        thread::sleep(Duration::from_millis(5));
    }
    reader
        .join()
        .map_err(|_| invalid("stdout thread panicked"))??;
    if let Some(count) = bursts {
        println!(
            "{}",
            server::burst_receipt(count, &rx.into_iter().collect::<Vec<_>>())?
        );
    } else if let Some(receipt) = receipt {
        println!("{}", receipt.finish(&rx.into_iter().collect::<Vec<_>>())?);
    } else if render {
        println!("SPIN_DUAL_RENDER_GUEST_PASS shared=16 isolated=16 exact_pages=32");
    } else {
        let lines = rx.into_iter().collect::<Vec<_>>();
        println!("{}", concurrent_receipt(&lines)?);
    }
    Ok(())
}
fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("native-profiles failed: {e}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn readiness_defaults_and_bounded_override() {
        for (mode, seconds) in [
            ("server", 15),
            ("burst", 15),
            ("render", 30),
            ("concurrent", 20),
        ] {
            assert_eq!(startup_seconds(mode, None).unwrap(), seconds);
            for n in ["1", "90", "9999"] {
                assert_eq!(
                    startup_seconds(mode, Some(n.as_ref())).unwrap(),
                    n.parse::<u64>().unwrap()
                );
            }
        }
        for bad in ["", "0", "01", "+1", "-1", "1.5", "1s", " 1", "10000"] {
            assert!(
                startup_seconds("server", Some(bad.as_ref())).is_err(),
                "{bad}"
            );
        }
    }

    #[test]
    fn render_requires_the_exact_page_and_headers() {
        let page = Case::Page("shared", 4);
        assert_eq!(
            page.path(),
            "/page/shared?name=4+%3Cscript%3E%26%22%27+%C3%A9%F0%9F%98%80%E4%B8%AD+%26amp%3B"
        );
        let document = concat!(
            "<!doctype html><html><head><title>Spin SSR</title></head>",
            "<body><main><h1>Hello from AttoLang</h1><p>4 ",
            "&lt;script&gt;&amp;&quot;&#39; é😀中 &amp;amp;</p></main></body></html>"
        );
        let wire=format!("HTTP/1.1 200 OK\r\ncontent-length: {}\r\nx-Actor-Mode: shared\r\nContent-Type: text/html; charset=utf-8\r\nX-Content-Type-Options: nosniff\r\n\r\n{document}",document.len());
        page.verify(wire.as_bytes()).unwrap();
        for invalid in [
            wire.replace("200 OK", "401 Denied"),
            wire.replace("shared", "isolated"),
            wire.replace("4 &lt;", "5 &lt;"),
            wire.replace("nosniff", "none"),
            wire.replace("text/html", "text/plain"),
            wire.replace("&amp;amp;", "&amp;"),
            wire.replace("é😀中", "é中😀"),
            wire.replace("content-length", "Transfer-Encoding"),
            wire.replace("shared", "shared\r\nX-Actor-Mode: shared"),
        ] {
            assert!(page.verify(invalid.as_bytes()).is_err(), "{invalid}");
        }
    }

    #[test]
    fn rejects_profile_mode_confusion_and_invalid_shutdown() {
        let ok = b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nX-Actor-Mode: isolated\r\n\r\nok\n";
        Case::Profile("isolated").verify(ok).unwrap();
        assert!(Case::Profile("shared").verify(ok).is_err());
        assert!(Case::Stop.verify(ok).is_err());
        let stop = b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nstop";
        Case::Stop.verify(stop).unwrap();
        for bad in [
            &stop[..stop.len() - 1],
            b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nX-Actor-Mode: shared\r\n\r\nstop",
            b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nTransfer-Encoding: chunked\r\n\r\nstop",
            b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nstop",
        ] {
            assert!(Case::Stop.verify(bad).is_err());
        }
    }

    #[test]
    fn counters_require_exact_retirement_and_overlap() {
        let mut lines = vec![r#"{"name":"routing.dispatch"}"#.to_owned(); 32];
        lines.extend(["SERVER_COUNTERS", "33", "0", "33", "0", "2"].map(String::from));
        let result = concurrent_receipt(&lines).unwrap();
        assert_eq!(result["routing_samples"], 32);
        for (offset, damaged) in [
            (0, r#"{"other":"routing.dispatch"}"#),
            (0, "{invalid"),
            (32, "wrong marker"),
            (33, "32"),
            (34, "1"),
            (35, "32"),
            (36, "1"),
            (37, "1"),
            (37, "34"),
            (37, "-1"),
        ] {
            let mut broken = lines.clone();
            broken[offset] = damaged.to_owned();
            assert!(concurrent_receipt(&broken).is_err(), "{offset} {damaged}");
        }
        for extra in [lines[0].clone(), "SERVER_COUNTERS".to_owned()] {
            let mut broken = lines.clone();
            broken.push(extra);
            assert!(concurrent_receipt(&broken).is_err());
        }
        assert!(concurrent_receipt(&lines[..37]).is_err());
    }
}
