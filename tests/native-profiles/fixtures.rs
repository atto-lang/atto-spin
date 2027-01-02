// Fixed data from tests/transport_security.py, limited to our own Spin child.
fn fixtures() -> Vec<(&'static str, String)> {
    Vec::from([
        (
            "te_and_cl_conflict",
            [PREFIX, "Transfer-Encoding: chunked\r\nContent-Length: 4\r\n\r\n0\r\n\r\n", SENTINEL].concat(),
        ),
        (
            "conflicting_duplicate_cl",
            [PREFIX, "Content-Length: 3\r\nContent-Length: 4\r\n\r\nxyz", SENTINEL].concat(),
        ),
        (
            "invalid_negative_cl",
            [PREFIX, "Content-Length: -1\r\n\r\n", SENTINEL].concat(),
        ),
        (
            "unsupported_transfer_coding",
            [PREFIX, "Transfer-Encoding: gzip\r\n\r\n", SENTINEL].concat(),
        ),
        (
            "invalid_chunk_size",
            [PREFIX, "Transfer-Encoding: chunked\r\n\r\nZ\r\n", SENTINEL].concat(),
        ),
        (
            "duplicate_host",
            ["GET /shared HTTP/1.1\r\nHost: localhost\r\nHost: attacker.test\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "mixed_case_duplicate_host",
            ["GET /shared HTTP/1.1\r\nHost: localhost\r\nhOsT: attacker.test\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "joined_host",
            ["GET /shared HTTP/1.1\r\nHost: localhost,attacker.test\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "blank_host",
            ["GET /shared HTTP/1.1\r\nHost:   \r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "missing_host",
            ["GET /shared HTTP/1.1\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "duplicate_equal_cl",
            [PREFIX, "Content-Length: 0\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "joined_cl",
            [PREFIX, "Content-Length: 0,0\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "signed_cl",
            [PREFIX, "Content-Length: +1\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "repeated_te",
            [PREFIX, "Transfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n0\r\n\r\n"].concat(),
        ),
        (
            "host_nonnumeric_port",
            ["GET /shared HTTP/1.1\r\nHost: example.test:abc\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_empty_authority",
            ["GET /shared HTTP/1.1\r\nHost: :8080\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_out_of_range_port",
            ["GET /shared HTTP/1.1\r\nHost: localhost:65536\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_invalid_ipv6",
            ["GET /shared HTTP/1.1\r\nHost: [gggg]\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_empty_port",
            ["GET /shared HTTP/1.1\r\nHost: localhost:\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_unbracketed_ipv6",
            ["GET /shared HTTP/1.1\r\nHost: ::1\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_percent_encoded_space",
            ["GET /shared HTTP/1.1\r\nHost: example.test%20attacker\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "host_uri_delimiter",
            ["GET /shared HTTP/1.1\r\nHost: localhost/other\r\nConnection: close\r\n\r\n"].concat(),
        ),
        (
            "oversized_header",
            ["GET /shared HTTP/1.1\r\nHost: localhost\r\nX-Oversized: ", &"x".repeat(12000), "\r\nConnection: close\r\n\r\n"].concat(),
        ),
    ])
}
