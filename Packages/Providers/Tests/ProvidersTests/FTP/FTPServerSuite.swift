import Testing

/// Groups every suite that talks to the local FTP test server and runs them one after another.
///
/// pyftpdlib on loopback mixes up data connections when dozens of sessions open passive ports
/// at once (a reply such as `226` arrives without its `150`). That's the test server, not the
/// client: one provider's real concurrency (its connection pool) is covered by ``FTPStressTests``.
@Suite(
    .serialized,
    .enabled(if: FTPTestServer.current != nil, "needs Tests/Integration/servers.sh and DUALPANE_INTEGRATION=1")
)
enum FTPServerSuite {}
