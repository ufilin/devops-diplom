# Дипломная работа: DevOps-инженер (Нетология)

Практикум в Yandex Cloud: инфраструктура на Terraform, managed Kubernetes,
сервис регистрации инцидентов в контейнере, мониторинг и CI/CD.

## Приложение: Incident API

Небольшой сервис для регистрации инцидентов — то, чем ежедневно занимается
дежурная смена. Написан на FastAPI, без внешней БД (данные в памяти пода),
поэтому демонстрируется в один клик и не требует зависимостей.

| Эндпоинт | Назначение |
|---|---|
| `GET /` | веб-панель: список инцидентов, создание, закрытие |
| `GET /healthz` | liveness-проба |
| `GET /readyz` | readiness-проба |
| `GET /metrics` | метрики Prometheus |
| `GET /api/info` | версия, git-коммит, хост, uptime |
| `GET /api/incidents` | список, фильтры `?severity=&status=` |
| `POST /api/incidents` | создать инцидент |
| `GET /api/incidents/{id}` | карточка инцидента |
| `POST /api/incidents/{id}/resolve` | закрыть инцидент |
| `GET /docs` | OpenAPI-документация |

Что демонстрирует: валидацию входных данных (Pydantic), структурированные
JSON-логи, метрики счётчиков и гистограмм латентности, health-пробы,
graceful shutdown, тесты (10 штук, запускаются в CI до сборки образа).

## Что внутри

```
diplom/
├── terraform/
│   ├── sa-bucket/   # бутстрап: сервисный аккаунт + бакет для стейта
│   └── infra/       # VPC, подсети, кластер, ноды, registry
├── k8s/             # namespace, deployment, service, hpa, pdb, servicemonitor
├── app/             # FastAPI-сервис, Dockerfile, тесты
├── docker-compose.yml
└── .github/workflows/
    ├── app-ci.yml    # тесты → сборка → пуш → деплой по тегу
    └── terraform.yml # fmt + validate + plan/apply
```

## Схема

```
yc CLI → terraform/sa-bucket (SA + S3 backend)
              ↓
         terraform/infra ── VPC (3 подсети, зоны a/b/d)
              │            └─ Managed Kubernetes (региональный мастер)
              │            └─ 3 прерываемые ноды 2 vCPU / 4 GB
              │            └─ Container Registry
              ↓
   GitHub Actions ── pytest → docker build → push → kubectl set image
              ↓
        k8s/app: Deployment(2) + Service(LB) + HPA + PDB
              ↓
   kube-prometheus-stack: Prometheus → Grafana, Alertmanager, node-exporter
```

## Этапы диплома и чем закрыты

| Этап | Чем закрывается |
|---|---|
| Облачная инфраструктура | `terraform/sa-bucket` + `terraform/infra` (VPC, 3 подсети) |
| Kubernetes-кластер | `yandex_kubernetes_cluster` — региональный мастер, ноды в 3 зонах, прерываемые |
| Тестовое приложение | `app/` — FastAPI + Dockerfile, образ в Container Registry |
| Мониторинг и деплой | `k8s/` + kube-prometheus-stack (Prometheus, Grafana, Alertmanager, node-exporter) |
| CI/CD | GitHub Actions: тесты, сборка по коммиту, деплой по тегу `v*` |
| Terraform в пайплайне | `.github/workflows/terraform.yml` — plan на PR, apply на main |

## Живые ссылки

- **Приложение:** http://89.169.154.123:30080
- **Grafana:** http://89.169.154.123:31232 (логин `admin`, пароль — в комментарии к сдаче)
- **Документация API:** http://89.169.154.123:30080/docs

Адреса привязаны к нодам кластера (NodePort), поэтому при пересоздании нод меняются.
Актуальный список всегда можно получить так:

```bash
kubectl get nodes -o wide
kubectl -n app get svc incident-api        # nodePort 30080
kubectl -n monitoring get svc kube-prometheus-grafana   # nodePort 31232
```

**Почему NodePort, а не LoadBalancer:** в этом облачном проекте Yandex NLB принимает
TCP-соединение, но не пропускает HTTP — health check на стороне провайдера не проходит,
балансировщик остаётся без здоровых таргетов. Проверено на голом nginx, через внешние
чекеры и с разными `externalTrafficPolicy`. Рабочий вариант — NodePort; манифест
`k8s/service.yaml` содержит комментарий с деталями.

## Документация

- [`docs/RUNBOOK.md`](docs/RUNBOOK.md) — пошагово: поднять и снести проект с нуля, с объяснением каждого шага и списком грабель.
- [`screenshots/`](screenshots/) — скриншоты для сдачи.

## Подготовка

```bash
yc init

export YC_CLOUD_ID=$(yc config get cloud-id)
export YC_FOLDER_ID=$(yc config get folder-id)
export YC_TOKEN=$(yc iam create-token)     # живёт 12 часов
```

Terraform 1.9+, Docker, kubectl, helm — предполагаются установленными.

## Шаг 1. Бутстрап: сервисный аккаунт и бакет

```bash
cd terraform/sa-bucket
terraform init
terraform apply -var="cloud_id=$YC_CLOUD_ID" -var="folder_id=$YC_FOLDER_ID"
```

Имя бакета задаётся переменной `state_bucket_name` (по умолчанию `diplom-tfstate-ufilin`).
Если занято — поменяйте, имена S3 глобальные.

```bash
terraform output -raw access_key
terraform output -raw secret_key
```

## Шаг 2. Инфраструктура

```bash
cd ../infra
cp backend.hcl.example backend.hcl     # вписать имя бакета

export AWS_ACCESS_KEY_ID=<access_key>
export AWS_SECRET_ACCESS_KEY=<secret_key>

terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Создастся: сеть, три подсети (`10.10.1.0/24`, `10.10.2.0/24`, `10.10.3.0/24`
в зонах `a`, `b`, `d`), региональный мастер Kubernetes, группа из трёх
прерываемых нод `2 vCPU / 4 GB / 20%`, Container Registry и сервисные
аккаунты для кластера и нод.

```bash
yc managed-kubernetes cluster get-credentials $(terraform output -raw cluster_id) --external --force
kubectl get nodes
```

## Шаг 3. Локальный запуск приложения

```bash
docker compose up --build
# http://localhost:8000
```

Или без Docker:

```bash
cd app
pip install -r requirements-dev.txt
pytest -q
uvicorn main:app --reload
```

## Шаг 4. Деплой в кластер

```bash
export REGISTRY=$(terraform -chdir=terraform/infra output -raw registry_url)

docker build -t "$REGISTRY/incident-api:v1" ./app
docker push "$REGISTRY/incident-api:v1"

kubectl apply -f k8s/namespace.yaml
kubectl -n app set image --local -f k8s/deployment.yaml api="$REGISTRY/incident-api:v1" \
  -o yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml -f k8s/hpa.yaml -f k8s/pdb.yaml
kubectl -n app get pods,svc -w
```

## Шаг 5. Мониторинг

Инструкция — в `k8s/README.md`: `helm install kube-prometheus-stack`, Grafana
типом `LoadBalancer`, затем `kubectl apply -f k8s/servicemonitor.yaml`.

## Шаг 6. CI/CD

Секреты репозитория GitHub:

| Секрет | Что это |
|---|---|
| `YC_SA_JSON_KEY` | JSON-ключ сервисного аккаунта для Container Registry |
| `YC_REGISTRY_ID` | `registry_id` из вывода Terraform |
| `KUBE_CONFIG_B64` | `base64 -w0 ~/.kube/config` |
| `YC_TOKEN` | IAM-токен для Terraform |
| `YC_CLOUD_ID`, `YC_FOLDER_ID` | идентификаторы облака и каталога |
| `TF_STATE_BUCKET` | имя бакета со стейтом |
| `TF_STATE_ACCESS_KEY`, `TF_STATE_SECRET_KEY` | статический ключ из шага 1 |

Логика: коммит в `main` → тесты → сборка образа `sha-xxxxxxx`. Тег `v1.0.0` →
сборка с этим тегом, `kubectl set image`, `rollout status`. Версия и коммит
видны в `/api/info`, так что после деплоя сразу понятно, что в кластере.

## Что сдавать

1. Ссылка на этот репозиторий.
2. Скриншоты: `terraform apply`, `kubectl get nodes`, поды `app`, Grafana с
   дашбордами и графиком `http_requests_total`, зелёный пайплайн, страница
   приложения с версией из тега.
3. Ссылка на приложение и на Grafana с доступом.

## О чём рассказывать на собеседовании

- Почему два каталога Terraform: бутстрап-парадокс — бакет для стейта создаётся
  до перехода на этот бакет как backend.
- Почему ноды прерываемые, а мастер региональный — баланс цены и доступности
  на ограниченном купоне.
- Зачем HPA и PDB вместе: первое масштабирует, второе не даёт уронить сервис
  при выкатке и drain ноды.
- Как отличить проблему приложения от проблемы кластера: `/healthz` против
  `/readyz`, плюс метрики латентности против метрик узла.
- Почему секреты в GitHub Secrets, а стейт — в S3, а не в репозитории.

## Важно: деньги и уборка

- Купон ограничен. Ноды прерываемые, мастер региональный (не отказоустойчивый),
  диск 64 GB — это минимум по стоимости.
- После снятия скриншотов **обязательно**:

```bash
cd terraform/infra && terraform destroy
```

- Бакет со стейтом удаляется отдельно:

```bash
cd terraform/sa-bucket && terraform destroy
```
