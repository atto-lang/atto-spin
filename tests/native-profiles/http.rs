//! Bounded client for the loopback port printed by our child.
use super::{invalid, Result, LIMIT};
use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{Shutdown, TcpStream};
use std::time::{Duration, Instant};

#[derive(Debug)]
pub(super) struct Response {
    pub status: u16,
    pub body: Vec<u8>,
    headers: HashMap<String, String>,
}

impl Response {
    pub fn header(&self, key: &str) -> Option<&str> {
        self.headers.get(key).map(String::as_str)
    }
}

fn line(input: &mut impl BufRead, remaining: &mut usize) -> Result<Vec<u8>> {
    let mut data = Vec::new();
    let n = input.take(*remaining as u64).read_until(b'\n', &mut data)?;
    *remaining -= n;
    if !data.ends_with(b"\r\n") {
        return Err(invalid(format!(
            "incomplete HTTP line: {n} bytes, {} bytes of capture budget remaining",
            *remaining
        )));
    }
    Ok(data)
}

fn read_response(input: &mut impl BufRead, suppress: bool, closed: bool) -> Result<Response> {
    let mut remaining = LIMIT;
    let mut head = Vec::new();
    loop {
        let field = line(input, &mut remaining)?;
        let last = field.len() == 2;
        head.extend_from_slice(&field);
        if last {
            break;
        }
    }
    let mut fields = [httparse::EMPTY_HEADER; 128];
    let mut parsed = httparse::Response::new(&mut fields);
    if !head.starts_with(b"HTTP/1.")
        || parsed.parse(&head).map_err(|e| invalid(e.to_string()))?
            != httparse::Status::Complete(head.len())
    {
        return Err(invalid("invalid HTTP response head"));
    }
    let status = parsed.code.ok_or_else(|| invalid("missing status"))?;
    let mut headers = HashMap::new();
    for field in parsed.headers.iter() {
        let key = field.name.to_ascii_lowercase();
        let value =
            std::str::from_utf8(field.value).map_err(|_| invalid("invalid header bytes"))?;
        if headers.insert(key.clone(), value.to_owned()).is_some()
            && (key.starts_with("x-")
                || matches!(
                    key.as_str(),
                    "content-length" | "transfer-encoding" | "allow"
                ))
        {
            return Err(invalid(format!("duplicate {key}")));
        }
    }
    let mut res = Response {
        status,
        headers,
        body: Vec::new(),
    };
    let length = match res.header("content-length") {
        None => None,
        Some(n) if n.len() <= 5 && n.bytes().all(|c| c.is_ascii_digit()) => Some(
            n.parse::<usize>()
                .map_err(|_| invalid("invalid response length"))?,
        ),
        _ => return Err(invalid("invalid length")),
    };
    let chunked = match res.header("transfer-encoding") {
        None => false,
        Some(t) if length.is_none() && t.eq_ignore_ascii_case("chunked") => true,
        _ => return Err(invalid("ambiguous or unknown framing")),
    };
    if suppress || status == 204 {
        return Ok(res);
    }
    if let Some(n) = length {
        if n > remaining {
            return Err(invalid("oversized body"));
        }
        res.body.resize(n, 0);
        input.read_exact(&mut res.body)?;
    } else if chunked {
        loop {
            let size = line(input, &mut remaining)?;
            let digits = &size[..size.len() - 2];
            if !(1..=8).contains(&digits.len()) || !digits.iter().all(u8::is_ascii_hexdigit) {
                return Err(invalid("invalid chunk length"));
            }
            let n = usize::from_str_radix(std::str::from_utf8(digits).unwrap(), 16)
                .map_err(|_| invalid("chunk overflow"))?;
            remaining = remaining
                .checked_sub(n)
                .ok_or_else(|| invalid("oversized response chunk"))?;
            let offset = res.body.len();
            res.body.resize(offset + n, 0);
            input.read_exact(&mut res.body[offset..])?;
            if line(input, &mut remaining)? != b"\r\n" {
                return Err(invalid("invalid chunk end or unexpected trailer"));
            }
            if n == 0 {
                break;
            }
        }
    } else if closed {
        input
            .take(remaining as u64 + 1)
            .read_to_end(&mut res.body)?;
        if res.body.len() > remaining
            || res
                .body
                .split(|&b| b == b'\n')
                .any(|s| s.starts_with(b"HTTP/1."))
        {
            return Err(invalid("oversized or ambiguous close-delimited body"));
        }
    } else {
        return Err(invalid("persistent response missing framing"));
    }
    Ok(res)
}

fn parse_closed(mut input: &[u8], head: bool) -> Result<Response> {
    let res = read_response(&mut input, head, true)?;
    if !input.is_empty() {
        return Err(invalid("surplus bytes after response"));
    }
    Ok(res)
}

fn socket(port: u16, timeout: Duration) -> Result<TcpStream> {
    let s = TcpStream::connect_timeout(&([127, 0, 0, 1], port).into(), timeout)?;
    s.set_read_timeout(Some(timeout))?;
    s.set_write_timeout(Some(timeout))?;
    Ok(s)
}

pub(super) fn abandon(port: u16) -> Result<()> {
    socket(port, Duration::from_secs(8))?
        .write_all(b"POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 100\r\n\r\nx")
}

pub(super) fn exchange(port: u16, wire: &[u8]) -> Result<Response> {
    closed_exchange(port, wire, false)
}

// Read until EOF so a server that sends bytes after HEAD actually fails.
pub(super) fn head(port: u16, path: &str, headers: &str) -> Result<Response> {
    let request = format!(
        "HEAD {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n{headers}Connection: close\r\n\r\n"
    );
    closed_exchange(port, request.as_bytes(), true)
}

fn closed_exchange(port: u16, wire: &[u8], head: bool) -> Result<Response> {
    let timeout = Duration::from_millis(3250);
    let mut socket = socket(port, timeout).map_err(|e| invalid(format!("open: {e}")))?;
    // Darwin may reject SO_RCVTIMEO after the peer has closed. Set a short
    // read interval before sending anything, and enforce one absolute deadline.
    socket.set_read_timeout(Some(Duration::from_millis(50)))?;
    socket
        .write_all(wire)
        .map_err(|e| invalid(format!("write: {e}")))?;
    let _ = socket.shutdown(Shutdown::Write);
    let start = Instant::now();
    let deadline = start + timeout;
    let mut first_byte = None;
    let mut body = Vec::new();
    let mut buf = [0; 8192];
    loop {
        let read = socket.read(&mut buf);
        let now = Instant::now();
        if now > deadline {
            let outcome = match read {
                Ok(0) => "eof".to_owned(),
                Ok(n) => format!("{n} bytes"),
                Err(e) => format!("{:?}", e.kind()),
            };
            let first = first_byte.map_or_else(|| "none".to_owned(), |ms: u128| ms.to_string());
            return Err(invalid(format!(
                "missing close before deadline: elapsed_ms={} first_byte_ms={first} captured={} last_read={outcome}",
                now.duration_since(start).as_millis(), body.len()
            )));
        }
        match read {
            Ok(0) => break,
            Ok(n) if body.len() + n < LIMIT => {
                first_byte.get_or_insert_with(|| now.duration_since(start).as_millis());
                body.extend_from_slice(&buf[..n]);
            }
            Ok(_) => return Err(invalid("wire capture limit reached")),
            Err(e) if e.kind() == io::ErrorKind::ConnectionReset => break,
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
            Err(e) => return Err(invalid(format!("read: {e}"))),
        }
    }
    parse_closed(&body, head)
}

pub(super) struct Connection(BufReader<TcpStream>, u16);
impl Connection {
    pub fn open(port: u16) -> Result<Self> {
        Ok(Self(
            BufReader::new(socket(port, Duration::from_secs(8))?),
            port,
        ))
    }
    pub fn request(
        &mut self,
        method: &str,
        path: &str,
        headers: &str,
        body: &[u8],
    ) -> Result<Response> {
        self.send(method, path, headers, body)?;
        self.response(method, path)
    }

    pub fn send(&mut self, method: &str, path: &str, headers: &str, body: &[u8]) -> Result<()> {
        let mut bytes = format!(
            "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nAccept-Encoding: identity\r\n{headers}",
            self.1
        );
        if method == "POST" && !headers.contains("Transfer-Encoding:") {
            bytes.push_str(&format!("Content-Length: {}\r\n", body.len()));
        }
        bytes.push_str("\r\n");
        let mut wire = bytes.into_bytes();
        wire.extend_from_slice(body);
        self.0.get_mut().write_all(&wire)
    }

    pub fn response(&mut self, method: &str, path: &str) -> Result<Response> {
        read_response(&mut self.0, method == "HEAD", false)
            .map_err(|e| invalid(format!("{method} {path}: {e}")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn incomplete_lines_distinguish_eof_from_partial_frames_without_echoing_data() {
        for wire in [b"".as_slice(), b"private", b"private\n"] {
            let mut input = wire;
            let mut remaining = LIMIT;
            let message = line(&mut input, &mut remaining).unwrap_err().to_string();
            assert!(message.contains(&format!("incomplete HTTP line: {} bytes,", wire.len())));
            assert!(!message.contains("private"));
        }
    }
    #[test]
    fn closed_response_must_be_complete_and_unique() {
        for tail in [
            "Content-Length: 1\r\n\r\n",
            "Content-Length: 0\r\n\r\nx",
            "Content-Length: 0\r\ncontent-Length: 0\r\n\r\n",
            "Content-Length: 0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
            "Transfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\nother",
            "Transfer-Encoding: chunked\r\n\r\n+0\r\n\r\n",
            "Transfer-Encoding: chunked\r\n\r\n0\r\n",
            "\r\nHTTP/1.1 200 OK\r\n\r\n",
        ] {
            assert!(
                parse_closed(
                    format!("HTTP/1.1 400 Bad Request\r\n{tail}").as_bytes(),
                    false
                )
                .is_err(),
                "{tail:?}"
            );
        }
        assert_eq!(
            parse_closed(
                b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n",
                false
            )
            .unwrap()
            .body,
            b"x"
        );
    }
}
