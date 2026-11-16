"""The application the pipeline ships.

Deliberately tiny, but not trivial: it reports the pod name and the image
version it is running, so "did my commit actually get deployed?" is answered by
looking at the page rather than by trusting the pipeline log.
"""

from __future__ import annotations

import os
import socket
from datetime import UTC, datetime

from flask import Flask, jsonify, render_template_string

APP_NAME = os.getenv("APP_NAME", "drydock")
APP_VERSION = os.getenv("APP_VERSION", "dev")
POD_NAME = os.getenv("POD_NAME") or socket.gethostname()
ENVIRONMENT = os.getenv("ENVIRONMENT", "local")
STARTED_AT = datetime.now(UTC)

PAGE = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>{{ app_name }}</title>
  <style>
    :root { color-scheme: dark; }
    body { margin: 0; min-height: 100vh; display: grid; place-items: center;
           font-family: ui-sans-serif, system-ui, sans-serif;
           background: #0b1020; color: #e6edf3; }
    .card { padding: 2.5rem 3rem; border-radius: 16px; text-align: center;
            background: #121a2e; border: 1px solid #22304d;
            box-shadow: 0 20px 60px rgba(0,0,0,.45); max-width: 34rem; }
    .dot { width: 12px; height: 12px; border-radius: 50%; display: inline-block;
           margin-right: .5rem; background: {{ colour }}; }
    h1 { margin: 0 0 .25rem; font-size: 1.6rem; letter-spacing: -.02em; }
    p.sub { margin: 0 0 1.5rem; color: #8b98b0; font-size: .95rem; }
    dl { display: grid; grid-template-columns: auto 1fr; gap: .5rem 1.25rem;
         text-align: left; margin: 0; font-size: .9rem; }
    dt { color: #8b98b0; }
    dd { margin: 0; font-family: ui-monospace, SFMono-Regular, monospace;
         color: #c8d3e6; overflow-wrap: anywhere; }
    footer { margin-top: 1.75rem; font-size: .78rem; color: #5d6b85; }
  </style>
</head>
<body>
  <main class="card">
    <h1><span class="dot"></span>{{ app_name }}</h1>
    <p class="sub">Served by one of {{ replicas }} replicas — refresh to hit another.</p>
    <dl>
      <dt>Pod</dt><dd>{{ pod }}</dd>
      <dt>Version</dt><dd>{{ version }}</dd>
      <dt>Environment</dt><dd>{{ environment }}</dd>
      <dt>Uptime</dt><dd>{{ uptime }}</dd>
      <dt>Requests</dt><dd>{{ requests }}</dd>
    </dl>
    <footer>Built, pushed and deployed by Jenkins &rarr; Docker Hub &rarr; k3d</footer>
  </main>
</body>
</html>
"""

# A stable colour per pod, so a refresh visibly moves you between replicas.
PALETTE = ("#4ade80", "#60a5fa", "#f472b6", "#fbbf24", "#a78bfa", "#22d3ee")


def _colour_for(pod: str) -> str:
    return PALETTE[sum(pod.encode()) % len(PALETTE)]


def _uptime(started: datetime) -> str:
    seconds = int((datetime.now(UTC) - started).total_seconds())
    minutes, seconds = divmod(seconds, 60)
    hours, minutes = divmod(minutes, 60)
    if hours:
        return f"{hours}h {minutes}m"
    if minutes:
        return f"{minutes}m {seconds}s"
    return f"{seconds}s"


def create_app() -> Flask:
    """Application factory, so tests get an isolated instance."""
    app = Flask(__name__)
    counter = {"requests": 0}

    @app.get("/")
    def index():
        counter["requests"] += 1
        return render_template_string(
            PAGE,
            app_name=APP_NAME,
            pod=POD_NAME,
            version=APP_VERSION,
            uptime=_uptime(STARTED_AT),
            requests=counter["requests"],
            environment=ENVIRONMENT,
            colour=_colour_for(POD_NAME),
            replicas=os.getenv("REPLICAS", "2"),
        )

    @app.get("/healthz")
    def healthz():
        """Liveness: the process can answer. Never touches external state."""
        return jsonify(status="ok", pod=POD_NAME)

    @app.get("/readyz")
    def readyz():
        """Readiness: safe to send traffic."""
        return jsonify(status="ready", pod=POD_NAME, version=APP_VERSION)

    @app.get("/api/info")
    def info():
        return jsonify(
            app=APP_NAME,
            version=APP_VERSION,
            pod=POD_NAME,
            environment=ENVIRONMENT,
            started_at=STARTED_AT.isoformat(),
            uptime=_uptime(STARTED_AT),
            requests=counter["requests"],
        )

    return app


app = create_app()

if __name__ == "__main__":  # pragma: no cover
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "5000")))
