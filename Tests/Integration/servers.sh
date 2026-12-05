#!/bin/sh
# Local test servers for DualPane integration tests. No Docker, no root, nothing installed globally.
#
#   Tests/Integration/servers.sh start   # sshd (SFTP), pyftpdlib (FTP/FTPS), moto (S3), wsgidav (WebDAV)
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
S3_PORT=${DUALPANE_IT_S3_PORT:-22023}
DAV_PORT=${DUALPANE_IT_DAV_PORT:-22024}
DAVS_PORT=${DUALPANE_IT_DAVS_PORT:-22025}
VENV="$HERE/.venv"

setup() {
    mkdir -p "$DIR/sftp-root" "$DIR/ftp-root" "$DIR/dav-root"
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
    # S3 (moto) and WebDAV (wsgidav) servers, added in M4.
    [ -x "$VENV/bin/moto_server" ] || "$VENV/bin/pip" install -q "moto[server]"
    [ -x "$VENV/bin/wsgidav" ] || "$VENV/bin/pip" install -q wsgidav cheroot
    for port in "$DAV_PORT" "$DAVS_PORT"; do
        tls=""
        if [ "$port" = "$DAVS_PORT" ]; then
            tls="\"ssl_certificate\": \"$DIR/ftp-cert.crt\", \"ssl_private_key\": \"$DIR/ftp-cert.key\","
        fi
        cat >"$DIR/wsgidav-$port.json" <<CONF
{
  "host": "127.0.0.1", "port": $port, $tls
  "provider_mapping": {"/": "$DIR/dav-root"},
  "http_authenticator": {"accept_basic": true, "accept_digest": true, "default_to_digest": false},
  "simple_dc": {"user_mapping": {"*": {"dualpane": {"password": "$(cat "$DIR/ftp-password")"}}}},
  "server_args": {"request_queue_size": 256, "numthreads": 64},
  "verbose": 1
}
CONF
    done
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
DUALPANE_IT_S3_ENDPOINT=http://127.0.0.1:$S3_PORT
DUALPANE_IT_DAV_URL=http://127.0.0.1:$DAV_PORT
DUALPANE_IT_DAVS_URL=https://127.0.0.1:$DAVS_PORT
DUALPANE_IT_DAV_USER=dualpane
DUALPANE_IT_DAV_PASSWORD_FILE=$DIR/ftp-password
DUALPANE_IT_DAV_CERT=$DIR/ftp-cert.crt
ENV
}

start() {
    setup
    stop >/dev/null 2>&1 || true
    /usr/sbin/sshd -f "$DIR/sshd_config" -E "$DIR/sshd.log"
    nohup "$VENV/bin/python" "$HERE/ftp_server.py" "$FTP_PORT" "$DIR/ftp-root" dualpane \
        "$(cat "$DIR/ftp-password")" "$DIR/ftp-cert.crt" "$DIR/ftp-cert.key" >"$DIR/ftp.log" 2>&1 &
    echo $! >"$DIR/ftp.pid"
    # moto accepts any access key; tests use "testing"/"testing".
    nohup "$VENV/bin/moto_server" -H 127.0.0.1 -p "$S3_PORT" >"$DIR/s3.log" 2>&1 &
    echo $! >"$DIR/s3.pid"
    for port in "$DAV_PORT" "$DAVS_PORT"; do
        nohup "$VENV/bin/wsgidav" --config "$DIR/wsgidav-$port.json" >"$DIR/dav-$port.log" 2>&1 &
        echo $! >"$DIR/dav-$port.pid"
    done
    write_env
    # moto takes a few seconds to import; wait for every port (up to 30 s each).
    for port in "$SFTP_PORT" "$FTP_PORT" "$S3_PORT" "$DAV_PORT" "$DAVS_PORT"; do
        tries=0
        until nc -z 127.0.0.1 "$port" 2>/dev/null; do
            tries=$((tries + 1))
            if [ "$tries" -gt 60 ]; then
                echo "port $port did not open; see $DIR/*.log" >&2
                exit 1
            fi
            sleep 0.5
        done
    done
    echo "servers up; env: $DIR/env"
}

stop() {
    for pidfile in "$DIR"/*.pid; do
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
