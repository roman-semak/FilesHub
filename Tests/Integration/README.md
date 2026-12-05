# Integration tests

Real servers for the remote providers' contract tests. They run locally only: CI has no servers.

```bash
Tests/Integration/servers.sh start          # sshd (SFTP) on 22022, pyftpdlib (FTP/FTPS) on 22021
set -a; . "$(Tests/Integration/servers.sh env)"; set +a
DUALPANE_INTEGRATION=1 swift test --package-path Packages/Providers
Tests/Integration/servers.sh stop
```

- No Docker, no root and no global installs. `sshd` is the system one, running as you with a
  throwaway key. pyftpdlib lives in `Tests/Integration/.venv`.
- Keys, the self-signed certificate, the FTP test password and the server roots are generated in
  `$TMPDIR/dualpane-integration` (override with `DUALPANE_IT_DIR`). They are test-only and never committed.
- The `sshd` can reach your whole disk as you. The tests must only work under `DUALPANE_IT_SFTP_ROOT`.
- Password auth over SSH can't be tested here: it needs root and PAM. Unit tests cover it.
