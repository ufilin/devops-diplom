# Kubernetes: приложение и мониторинг

## Применение манифестов

```bash
kubectl apply -f namespace.yaml
kubectl apply -f deployment.yaml      # IMAGE_PLACEHOLDER заменить на реальный образ
kubectl apply -f service.yaml
kubectl apply -f hpa.yaml
kubectl apply -f pdb.yaml
```

Вручную образ подставляется так:

```bash
kubectl -n app set image deployment/incident-api api=cr.yandex/<registry_id>/incident-api:v1
```

Внешний адрес приложения (выдаётся 1–2 минуты):

```bash
kubectl -n app get svc incident-api -w
```

## Мониторинг

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade --install kube-prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring --create-namespace \
  --set grafana.adminPassword='<пароль>' \
  --set grafana.service.type=LoadBalancer \
  --set prometheus.service.type=ClusterIP \
  --set alertmanager.enabled=true
```

Имя релиза (`kube-prometheus`) завязано на лейбл `release` в `servicemonitor.yaml` —
если назовёте релиз иначе, поправьте лейбл.

```bash
kubectl -n monitoring get svc kube-prometheus-grafana   # внешний адрес
kubectl apply -f servicemonitor.yaml                    # после установки CRD
kubectl -n monitoring get servicemonitors
```

Через пару минут в Grafana (Dashboards → Browse) появятся дашборды кластера,
а в Explore по метрике `http_requests_total` — трафик приложения.

## Полезные метрики приложения

| Метрика | Что показывает |
|---|---|
| `http_requests_total` | RPS по методам, путям и кодам ответа |
| `http_request_duration_seconds` | Латентность (гистограмма, p50/p95/p99) |
| `incidents_created_total` | Сколько инцидентов создано по важности |
| `incidents_open` | Сколько сейчас открыто |
| `service_uptime_seconds` | Время работы процесса |

## Дашборд приложения

`grafana-dashboard.json` — готовый дашборд с метриками сервиса (RPS по эндпоинтам,
p95 латентности, открытые инциденты, ошибки 5xx). Импорт:

```bash
curl -X POST -u admin:<пароль> -H 'Content-Type: application/json' \
  -d "{\"dashboard\": $(cat k8s/grafana-dashboard.json), \"overwrite\": true}" \
  http://<grafana-host>/api/dashboards/db
```
