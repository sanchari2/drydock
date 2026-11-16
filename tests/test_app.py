"""Tests the pipeline runs before it builds an image.

Small on purpose: the point of this stage is to prove the pipeline can fail
fast, not to reach a coverage number. Each test builds its own app instance via
the factory, so the request counter starts at zero every time.
"""

from __future__ import annotations

import pytest

import app as application


@pytest.fixture
def client():
    test_app = application.create_app()
    test_app.config.update(TESTING=True)
    return test_app.test_client()


def test_index_renders_the_pod_name(client):
    response = client.get("/")
    assert response.status_code == 200
    body = response.get_data(as_text=True)
    assert application.POD_NAME in body
    assert application.APP_NAME in body


def test_index_counts_requests(client):
    client.get("/")
    body = client.get("/").get_data(as_text=True)
    assert "<dd>2</dd>" in body


def test_healthz_is_liveness_only(client):
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.get_json()["status"] == "ok"


def test_readyz_reports_the_version(client):
    payload = client.get("/readyz").get_json()
    assert payload["status"] == "ready"
    assert payload["version"] == application.APP_VERSION


def test_api_info_shape(client):
    payload = client.get("/api/info").get_json()
    assert set(payload) == {
        "app",
        "version",
        "pod",
        "environment",
        "started_at",
        "uptime",
        "requests",
    }
    assert payload["app"] == application.APP_NAME


def test_environment_defaults_to_local(client):
    assert client.get("/api/info").get_json()["environment"] == "local"


def test_unknown_path_is_404(client):
    assert client.get("/nope").status_code == 404


def test_colour_is_stable_per_pod():
    assert application._colour_for("drydock-abc") == application._colour_for("drydock-abc")


def test_uptime_formats_seconds_minutes_and_hours():
    from datetime import UTC, datetime, timedelta

    now = datetime.now(UTC)
    assert application._uptime(now - timedelta(seconds=5)).endswith("s")
    assert "m" in application._uptime(now - timedelta(minutes=5))
    assert application._uptime(now - timedelta(hours=3)).startswith("3h")
