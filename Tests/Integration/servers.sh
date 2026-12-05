#!/bin/sh
# Local test servers for DualPane integration tests. No Docker, no root, nothing installed globally.
#
#   Tests/Integration/servers.sh start   # start sshd (SFTP) and pyftpdlib (FTP/FTPS)
#   Tests/Integration/servers.sh stop
#   Tests/Integration/servers.sh env     # print the env file path for the tests
#
# Everything lives in $DUALPANE_IT_DIR (default: $TMPDIR/dualpane-integration):
# throwaway host keys, a client key, a self-signed certificate and the server roots.
# The sshd runs as the current user with key auth only (password auth needs root/PAM).
# Tests must only touch the folders under that directory.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
TMP_BASE=${TMPDIR:-/tmp}
DIR=${DUALPANE_IT_DIR:-${TMP_BASE%/}/dualpane-integration}
SFTP_PORT=${DUALPANE_IT_SFTP_PORT:-22022}
FTP_PORT=${DUALPANE_IT_FTP_PORT:-22021}
VENV="$HERE/.venv"

setup() {
    mkdir -p "$DIR/sftp-root" "$DIR/ftp-root"
    chmod 700 "$DIR"
    [ -f "$DIR/host_ed25519" ] || ssh-keygen -q -t ed25519 -N "" -C dualpane-test-host -f "$DIR/host_ed25519"
    [ -f "$DIR/client_ed25519" ] || ssh-keygen -q -t ed25519 -N "" -C dualpane-test-client -f "$DIR/client_ed25519"
    cp "$DIR/client_ed25519.pub" "$DIR/authorized_keys"
    chmod 600 "$DIR/authorized_keys"
    if [ ! -f "$DIR/ftp-cert.crt" ]; then
        openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=127.0.0.1" \
            -keyout "$DIR/ftp-cert.key" -out "$DIR/ftp-cert.crt" 2>/dev/null
    fi
    [ -f "$DIR/ftp-password" ] || LC_ALL=C tr -dc 'a-zA-Z0-9' </dev/urandom | head -c 24 >"$DIR/ftp-password"
    cat >"$DIR/sshd_config" <<CONF
Port $SFTP_PORT
ListenAddress 127.0.0.1
HostKey $DIR/host_ed25519
PidFile $DIR/sshd.pid
AuthorizedKeysFile $DIR/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
Subsystem sftp internal-sftp
# Tests open many connections in parallel; the default (10) drops some.
MaxStartups 200
CONF
    if [ ! -x "$VENV/bin/python" ]; then
        python3 -m venv "$VENV"
        "$VENV/bin/pip" install -q pyftpdlib pyopenssl
    fi
}

write_env() {
    cat >"$DIR/env" <<ENV
DUALPANE_IT_SFTP_HOST=127.0.0.1
DUALPANE_IT_SFTP_PORT=$SFTP_PORT
DUALPANE_IT_SFTP_USER=$(id -un)
DUALPANE_IT_SFTP_KEY=$DIR/client_ed25519
DUALPANE_IT_SFTP_HOST_KEY=$DIR/host_ed25519.pub
DUALPANE_IT_SFTP_ROOT=$DIR/sftp-root
DUALPANE_IT_FTP_HOST=127.0.0.1
DUALPANE_IT_FTP_PORT=$FTP_PORT
DUALPANE_IT_FTP_USER=dualpane
DUALPANE_IT_FTP_PASSWORD_FILE=$DIR/ftp-password
DUALPANE_IT_FTP_CERT=$DIR/ftp-cert.crt
ENV
}

start() {
    setup
    stop >/dev/null 2>&1 || true
    /usr/sbin/sshd -f "$DIR/sshd_config" -E "$DIR/sshd.log"
    nohup "$VENV/bin/python" "$HERE/ftp_server.py" "$FTP_PORT" "$DIR/ftp-root" dualpane \
        "$(cat "$DIR/ftp-password")" "$DIR/ftp-cert.crt" "$DIR/ftp-cert.key" >"$DIR/ftp.log" 2>&1 &
    echo $! >"$DIR/ftp.pid"
    write_env
    sleep 1
    nc -z 127.0.0.1 "$SFTP_PORT" && nc -z 127.0.0.1 "$FTP_PORT"
    echo "servers up; env: $DIR/env"
}

stop() {
    for pidfile in "$DIR/sshd.pid" "$DIR/ftp.pid"; do
        if [ -f "$pidfile" ]; then
            kill "$(cat "$pidfile")" 2>/dev/null || true
            rm -f "$pidfile"
        fi
    done
}

case "${1:-}" in
start) start ;;
stop) stop ;;
env) echo "$DIR/env" ;;
*) echo "usage: $0 start|stop|env" >&2; exit 2 ;;
esac
