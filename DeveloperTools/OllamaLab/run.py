#!/usr/bin/env python3
import http.server
import socketserver
import os
import webbrowser
import subprocess
import sys
import socket

CANDIDATE_PORTS = [9898, 9999, 8123, 8420, 8990]
DIRECTORY = os.path.dirname(os.path.abspath(__file__))

class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=DIRECTORY, **kwargs)

def is_port_in_use(port):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        return s.connect_ex(('127.0.0.1', port)) == 0

def find_free_port():
    for port in CANDIDATE_PORTS:
        if not is_port_in_use(port):
            try:
                # Test bind
                with socketserver.TCPServer(("127.0.0.1", port), Handler) as s:
                    return port
            except OSError:
                continue
    # Fallback to ephemeral port
    with socketserver.TCPServer(("127.0.0.1", 0), Handler) as s:
        return s.server_address[1]

def open_browser(url):
    try:
        subprocess.run(["open", "-a", "Google Chrome", url], check=True)
    except Exception:
        webbrowser.open(url)

if __name__ == "__main__":
    os.chdir(DIRECTORY)
    port = find_free_port()
    url = f"http://localhost:{port}"

    socketserver.TCPServer.allow_reuse_address = True
    server = socketserver.TCPServer(("127.0.0.1", port), Handler)

    print(f"\n==========================================")
    print(f"🚀 Ollama Vision Lab running at: {url}")
    print(f"📁 Serving: {DIRECTORY}")
    print(f"==========================================\n")

    open_browser(url)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down Ollama Vision Lab...")
        server.server_close()
        sys.exit(0)
