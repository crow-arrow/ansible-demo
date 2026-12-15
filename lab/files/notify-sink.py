#!/usr/bin/env python3
"""Lab only: stands in for ntfy, Healthchecks and an SMTP server.

Every HTTP request (ntfy message, Healthchecks ping) and every email is
appended as one JSON line to the log file, which lab/verify.yml reads.

    notify-sink.py <log file> <address> <http port> <smtp port>

It listens on the VM's own address: reachable from the other VM and from
containers on this one, with ufw deciding who may connect.
"""
import json
import socketserver
import sys
import threading
import time
from email.header import decode_header, make_header
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG, ADDRESS = sys.argv[1], sys.argv[2]
HTTP_PORT, SMTP_PORT = int(sys.argv[3]), int(sys.argv[4])
LOCK = threading.Lock()


def record(entry):
    entry["time"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    with LOCK, open(LOG, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(entry) + "\n")


class HttpHandler(BaseHTTPRequestHandler):
    def _handle(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length).decode("utf-8", "replace") if length else ""
        # http.server reads headers as Latin-1; clients send UTF-8.
        title = self.headers.get("Title", "").encode("latin-1", "replace").decode("utf-8", "replace")
        priority = self.headers.get("Priority", "")
        # ntfy's JSON form (Beszel sends it): title and priority in the body.
        try:
            message = json.loads(body) if body.startswith("{") else None
        except ValueError:
            message = None
        if isinstance(message, dict):
            title = str(message.get("title", title))
            priority = str(message.get("priority", priority))
        record({
            "kind": "http",
            "method": self.command,
            "path": self.path,
            "title": title,
            "priority": priority,
            "body": body[:2000],
        })
        # ntfy answers with the message as JSON; clients may parse it.
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"id": "lab", "event": "message"}\n')

    do_GET = do_POST = do_PUT = do_HEAD = _handle

    def log_message(self, *args):
        pass


class SmtpHandler(socketserver.StreamRequestHandler):
    """Just enough SMTP to accept a message without auth or TLS."""

    def reply(self, line):
        self.wfile.write((line + "\r\n").encode())

    def handle(self):
        self.reply("220 lab-notify-sink ESMTP")
        rcpt = []
        while True:
            raw = self.rfile.readline()
            if not raw:
                return
            command = raw.decode("utf-8", "replace").strip()
            verb = command.split(" ", 1)[0].upper()
            if verb in ("EHLO", "HELO"):
                self.reply("250 lab-notify-sink")
            elif verb == "MAIL":
                rcpt = []
                self.reply("250 OK")
            elif verb == "RCPT":
                rcpt.append(command.split(":", 1)[-1].strip())
                self.reply("250 OK")
            elif verb == "DATA":
                self.reply("354 End data with <CR><LF>.<CR><LF>")
                lines = []
                while True:
                    line = self.rfile.readline().decode("utf-8", "replace")
                    if not line or line.rstrip("\r\n") == ".":
                        break
                    lines.append(line.rstrip("\r\n"))
                subject = next((l[8:].strip() for l in lines if l.lower().startswith("subject:")), "")
                # Mail clients send non-ASCII subjects encoded (RFC 2047,
                # "=?UTF-8?q?...?="). Log the readable text.
                subject = str(make_header(decode_header(subject)))
                record({"kind": "smtp", "to": rcpt, "subject": subject})
                self.reply("250 OK")
            elif verb == "QUIT":
                self.reply("221 Bye")
                return
            else:
                self.reply("250 OK")


class SmtpServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


smtp = SmtpServer((ADDRESS, SMTP_PORT), SmtpHandler)
threading.Thread(target=smtp.serve_forever, daemon=True).start()
ThreadingHTTPServer((ADDRESS, HTTP_PORT), HttpHandler).serve_forever()
