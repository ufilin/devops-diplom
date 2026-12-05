# Kubernetes-манифесты

Порядок применения:

```bash
kubectl apply -f namespace.yaml
kubectl apply -f deployment.yaml
kubectl apply -f service.yaml
```

`IMAGE_PLACEHOLDER` в `deployment.yaml` подставляется пайплайном при деплое.
Если применяете вручную, замените на `cr.yandex/<registry_id>/app:<tag>`.

Внешний IP сервиса (снаружи выдаётся 1–2 минуты):

```bash
kubectl -n app get svc app
```

## Мониторинг

Ставится отдельно, чартами kube-prometheus-stack:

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

После установки:

```bash
kubectl -n monitoring get svc kube-prometheus-grafana   # внешний адрес Grafana
kubectl -n monitoring get pods                          # prometheus, alertmanager, node-exporter
```

Логин Grafana: `admin` / пароль из `--set grafana.adminPassword`.
