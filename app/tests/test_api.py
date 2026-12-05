from fastapi.testclient import TestClient

import main

client = TestClient(main.app)


def setup_function():
    """Перед каждым тестом — чистый набор данных."""
    main.incidents.clear()
    main._seed()


def test_healthz():
    assert client.get("/healthz").json() == {"status": "ok"}


def test_readyz():
    assert client.get("/readyz").json() == {"status": "ready"}


def test_info():
    body = client.get("/api/info").json()
    assert body["service"] == "incident-api"
    assert body["incidents_total"] == 3


def test_metrics_exposed():
    text = client.get("/metrics").text
    assert "http_requests_total" in text
    assert "incidents_open" in text


def test_create_incident():
    response = client.post(
        "/api/incidents",
        json={"service": "payments-api", "severity": "major", "summary": "Ошибки 502"},
    )
    assert response.status_code == 201
    body = response.json()
    assert body["status"] == "open"
    assert body["severity"] == "major"


def test_create_incident_validation():
    response = client.post(
        "/api/incidents", json={"service": "", "severity": "major", "summary": "x"}
    )
    assert response.status_code == 422


def test_filter_by_severity():
    critical = client.get("/api/incidents", params={"severity": "critical"}).json()
    assert len(critical) == 1
    assert critical[0]["severity"] == "critical"


def test_filter_by_status():
    open_only = client.get("/api/incidents", params={"status": "open"}).json()
    assert len(open_only) == 3


def test_resolve_incident():
    incident_id = client.get("/api/incidents").json()[0]["id"]
    body = client.post(f"/api/incidents/{incident_id}/resolve").json()
    assert body["status"] == "resolved"
    assert body["resolved_at"] is not None


def test_resolve_missing():
    assert client.post("/api/incidents/nope/resolve").status_code == 404
