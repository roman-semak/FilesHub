"""Test FTP server for DualPane integration tests (never for real use).

Serves one user on 127.0.0.1. Plain FTP and explicit TLS (AUTH TLS) on the same port.
Usage: ftp_server.py <port> <root> <user> <password> <cert> <key>
"""
import logging
import os
import sys

from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import TLS_FTPHandler
from pyftpdlib.log import config_logging
from pyftpdlib.servers import FTPServer


class Handler(TLS_FTPHandler):
    """FTP, plus one server quirk the tests need."""

    def ftp_RNTO(self, path):
        # Some servers won't rename onto an existing file. Folders named "no-replace-*" act like
        # them, so the path that parks the old file first gets tested.
        if "no-replace-" in path and os.path.exists(path):
            self._rnfr = None
            self.respond("553 File exists.")
            return None
        return super().ftp_RNTO(path)


def main() -> None:
    port, root, user, password, cert, key = sys.argv[1:7]
    # DUALPANE_FTP_DEBUG=1 logs every command and reply (ftp.log), to debug protocol issues.
    if os.environ.get("DUALPANE_FTP_DEBUG") == "1":
        config_logging(level=logging.DEBUG)
    authorizer = DummyAuthorizer()
    authorizer.add_user(user, password, root, perm="elradfmwMT")

    handler = Handler
    handler.authorizer = authorizer
    handler.certfile = cert
    handler.keyfile = key
    # Plain FTP stays allowed so one server covers both FTP and explicit FTPS.
    handler.tls_control_required = False
    handler.tls_data_required = False
    # Wide range: parallel tests open many data connections and ports linger in TIME_WAIT.
    handler.passive_ports = range(22100, 23100)
    handler.permit_foreign_addresses = False

    server = FTPServer(("127.0.0.1", int(port)), handler, backlog=512)
    server.serve_forever()


if __name__ == "__main__":
    main()
