# Integration tests

Real servers for the remote providers' contract tests. They run locally only: CI has no servers.

```bash
Tests/Integration/servers.sh start          # SFTP 22022, FTP/FTPS 22021, S3 (moto) 22023, WebDAV 22024 / WebDAVS 22025
set -a; . "$(Tests/Integration/servers.sh env)"; set +a
DUALPANE_INTEGRATION=1 swift test --package-path Packages/Providers
Tests/Integration/servers.sh stop
```

- No Docker, no root and no global installs. `sshd` is the system one, running as you with a
  throwaway key. pyftpdlib, moto and wsgidav live in `Tests/Integration/.venv`.
- S3 (moto) accepts any access key; tests use `testing`/`testing`. It is close to AWS but not equal:
  edge cases get a manual run against real R2 or MinIO.
- WebDAV (wsgidav) serves `dav-root` over http and https (self-signed certificate) for user `dualpane`.
- Keys, the self-signed certificate, the FTP test password and the server roots are generated in
  `$TMPDIR/dualpane-integration` (override with `DUALPANE_IT_DIR`). They are test-only and never committed.
- The `sshd` can reach your whole disk as you. The tests must only work under `DUALPANE_IT_SFTP_ROOT`.
- Password auth over SSH can't be tested here: it needs root and PAM. Unit tests cover it.
- Dropped connections are simulated with a `TCPRelay` inside the tests, so only that test's
  connection breaks.
- `DUALPANE_FTP_DEBUG=1 Tests/Integration/servers.sh start` makes pyftpdlib log every command and
  reply to `ftp.log`, for debugging protocol problems.
