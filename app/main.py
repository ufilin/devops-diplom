"""Incident API — сервис регистрации инцидентов.

Демонстрирует в дипломном проекте:
  * health/readiness-эндпоинты для Kubernetes-проб;
  * метрики Prometheus (счётчики, гистограмма латентности);
  * структурированные логи;
  * graceful shutdown;
  * валидацию входных данных и тесты.
"""

import json
import logging
import os
import socket
import sys
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Literal

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import FileResponse, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest
from pydantic import BaseModel, Field

SERVICE_NAME = "incident-api"
VERSION = os.getenv("APP_VERSION", "dev")
COMMIT = os.getenv("GIT_COMMIT", "unknown")
STARTED_AT = time.time()

SEVERITY = Literal["critical", "major", "minor", "info"]
STATUS = Literal["open", "resolved"]


# ---------------------------------------------------------------- логирование
class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "ts": datetime.now(timezone.utc).isoformat(timespec="milliseconds"),
            "level": record.levelname,
            "logger": record.name,
            "msg": record.getMessage(),
        }
        for key in ("method", "path", "status", "duration_ms"):
            value = getattr(record, key, None)
            if value is not None:
                payload[key] = value
        return json.dumps(payload, ensure_ascii=False)


handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(JsonFormatter())
logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"), handlers=[handler])
log = logging.getLogger(SERVICE_NAME)


# -------------------------------------------------------------------- метрики
REQUESTS = Counter(
    "http_requests_total", "Всего HTTP-запросов", ["method", "path", "status"]
)
LATENCY = Histogram(
    "http_request_duration_seconds",
    "Длительность HTTP-запросов",
    ["method", "path"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5),
)
INCIDENTS_CREATED = Counter(
    "incidents_created_total", "Создано инцидентов", ["severity"]
)
INCIDENTS_OPEN = Gauge("incidents_open", "Инцидентов в статусе open")
UPTIME = Gauge("service_uptime_seconds", "Время работы сервиса")


# ------------------------------------------------------------------- хранилище
# В учебном проекте данные держим в памяти: ноль зависимостей, перезапуск пода
# не ломает демонстрацию. В проде здесь был бы PostgreSQL.
incidents: dict[str, dict] = {}


class IncidentIn(BaseModel):
    service: str = Field(min_length=1, max_length=64, examples=["payments-api"])
    severity: SEVERITY = Field(examples=["critical"])
    summary: str = Field(min_length=3, max_length=500)
    source: str = Field(default="manual", max_length=32)


class Incident(IncidentIn):
    id: str
    status: STATUS = "open"
    created_at: str
    resolved_at: str | None = None


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _recount_open() -> None:
    INCIDENTS_OPEN.set(sum(1 for i in incidents.values() if i["status"] == "open"))


def _seed() -> None:
    demo = [
        ("payments-api", "critical", "5xx на оплате, время ответа > 30s"),
        ("auth-service", "major", "Растёт доля ошибок входа по SSO"),
        ("notification-worker", "minor", "Очередь писем отстаёт на 15 минут"),
    ]
    for service, severity, summary in demo:
        incident = Incident(
            id=str(uuid.uuid4()),
            service=service,
            severity=severity,
            summary=summary,
            source="seed",
            created_at=_now(),
        )
        incidents[incident.id] = incident.model_dump()
    _recount_open()


# ---------------------------------------------------------------------- жизнь
@asynccontextmanager
async def lifespan(app: FastAPI):
    if not incidents:
        _seed()
    UPTIME.set_function(lambda: time.time() - STARTED_AT)
    log.info("service started", extra={"status": "ok"})
    yield
    log.info("service stopped", extra={"status": "ok"})


app = FastAPI(
    title="Incident API",
    version=VERSION,
    description="Сервис регистрации инцидентов для дипломного проекта",
    lifespan=lifespan,
)


@app.middleware("http")
async def metrics_middleware(request: Request, call_next):
    started = time.perf_counter()
    response = await call_next(request)
    elapsed = time.perf_counter() - started
    route = request.scope.get("route")
    path = getattr(route, "path", request.url.path)
    REQUESTS.labels(request.method, path, str(response.status_code)).inc()
    LATENCY.labels(request.method, path).observe(elapsed)
    if path not in ("/metrics", "/healthz", "/readyz"):
        log.info(
            "request",
            extra={
                "method": request.method,
                "path": path,
                "status": response.status_code,
                "duration_ms": round(elapsed * 1000, 2),
            },
        )
    return response


# ------------------------------------------------------------------ служебные
@app.get("/healthz", tags=["service"])
def healthz() -> dict:
    """Liveness: процесс жив и отвечает."""
    return {"status": "ok"}


@app.get("/readyz", tags=["service"])
def readyz() -> dict:
    """Readiness: сервис готов принимать трафик."""
    if incidents is None:  # страховка на будущее, если появится внешнее хранилище
        raise HTTPException(503, "storage not ready")
    return {"status": "ready"}


@app.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/info", tags=["service"])
def info() -> dict:
    return {
        "service": SERVICE_NAME,
        "version": VERSION,
        "commit": COMMIT,
        "hostname": socket.gethostname(),
        "uptime_seconds": round(time.time() - STARTED_AT, 1),
        "incidents_total": len(incidents),
    }


# ------------------------------------------------------------------ инциденты
@app.get("/api/incidents", tags=["incidents"])
def list_incidents(
    severity: SEVERITY | None = Query(default=None, description="Фильтр по важности"),
    status: STATUS | None = Query(default=None, description="Фильтр по статусу"),
) -> list[dict]:
    result = list(incidents.values())
    if severity:
        result = [i for i in result if i["severity"] == severity]
    if status:
        result = [i for i in result if i["status"] == status]
    return sorted(result, key=lambda i: i["created_at"], reverse=True)


@app.post("/api/incidents", status_code=201, tags=["incidents"])
def create_incident(payload: IncidentIn) -> dict:
    incident = Incident(id=str(uuid.uuid4()), created_at=_now(), **payload.model_dump())
    incidents[incident.id] = incident.model_dump()
    INCIDENTS_CREATED.labels(incident.severity).inc()
    _recount_open()
    return incident.model_dump()


@app.get("/api/incidents/{incident_id}", tags=["incidents"])
def get_incident(incident_id: str) -> dict:
    incident = incidents.get(incident_id)
    if not incident:
        raise HTTPException(404, "incident not found")
    return incident


@app.post("/api/incidents/{incident_id}/resolve", tags=["incidents"])
def resolve_incident(incident_id: str) -> dict:
    incident = incidents.get(incident_id)
    if not incident:
        raise HTTPException(404, "incident not found")
    if incident["status"] == "resolved":
        return incident
    incident["status"] = "resolved"
    incident["resolved_at"] = _now()
    _recount_open()
    return incident


@app.get("/", include_in_schema=False)
def index() -> FileResponse:
    return FileResponse(os.path.join(os.path.dirname(__file__), "static", "index.html"))
