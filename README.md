# Дипломная работа: DevOps-инженер (Нетология)

Практикум в Yandex Cloud: инфраструктура на Terraform, managed Kubernetes,
тестовое приложение в контейнере, мониторинг и CI/CD.

## Что внутри

```
diplom/
├── terraform/
│   ├── sa-bucket/   # бутстрап: сервисный аккаунт + бакет для стейта
│   └── infra/       # VPC, подсети, кластер, ноды, registry
├── k8s/             # namespace, deployment, service, инструкция по мониторингу
├── app/             # nginx + Dockerfile
└── .github/workflows/
    ├── app-ci.yml   # сборка образа, пуш, деплой по тегу
    └── terraform.yml # fmt + validate + plan/apply
```

## Схема, которую собираем

| Этап диплома | Чем закрывается |
|---|---|
| Облачная инфраструктура | `terraform/sa-bucket` + `terraform/infra` (VPC, 3 подсети) |
| Kubernetes-кластер | `yandex_kubernetes_cluster` — региональный мастер, ноды в 3 зонах, прерываемые |
| Тестовое приложение | `app/` — nginx + Dockerfile, образ в Container Registry |
| Мониторинг и деплой | `k8s/` + kube-prometheus-stack (Prometheus, Grafana, Alertmanager, node-exporter) |
| CI/CD | GitHub Actions: сборка по коммиту, деплой по тегу `v*` |
| Terraform в пайплайне | `.github/workflows/terraform.yml` — plan на PR, apply на main |

## Подготовка

```bash
# 1. Авторизация в облаке (один раз)
yc init

# 2. Идентификаторы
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

Сохраните креды для backend:

```bash
terraform output -raw access_key
terraform output -raw secret_key
```

## Шаг 2. Инфраструктура

```bash
cd ../infra
cp backend.hcl.example backend.hcl
# впишите в backend.hcl имя бакета из шага 1

export AWS_ACCESS_KEY_ID=<access_key>
export AWS_SECRET_ACCESS_KEY=<secret_key>

terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Что создастся: сеть, три подсети (`10.10.1.0/24`, `10.10.2.0/24`, `10.10.3.0/24`
в зонах `a`, `b`, `d`), региональный мастер Kubernetes, группа из трёх прерываемых
нод `2 vCPU / 4 GB / 20%`, Container Registry и сервисные аккаунты для кластера и нод.

Подключение к кластеру:

```bash
yc managed-kubernetes cluster get-credentials $(terraform output -raw cluster_id) --external --force
kubectl get nodes
```

## Шаг 3. Приложение и деплой

```bash
export REGISTRY=$(terraform output -raw registry_url)

docker build -t "$REGISTRY/app:v1" ./app
docker push "$REGISTRY/app:v1"

cd ..
kubectl apply -f k8s/namespace.yaml
sed "s|IMAGE_PLACEHOLDER|$REGISTRY/app:v1|" k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml
kubectl -n app get svc app -w      # ждём EXTERNAL-IP
```

## Шаг 4. Мониторинг

Инструкция — в `k8s/README.md`. Коротко: `helm install kube-prometheus-stack`,
тип сервиса Grafana — `LoadBalancer`, доступ по внешнему IP на 80 порту.

## Шаг 5. CI/CD

В настройках репозитория GitHub добавьте секреты:

| Секрет | Что это |
|---|---|
| `YC_SA_JSON_KEY` | JSON-ключ сервисного аккаунта для Container Registry |
| `YC_REGISTRY_ID` | `registry_id` из вывода Terraform |
| `KUBE_CONFIG_B64` | `base64 -w0 ~/.kube/config` |
| `YC_TOKEN` | IAM-токен для Terraform (лучше — ключ сервисного аккаунта) |
| `YC_CLOUD_ID`, `YC_FOLDER_ID` | идентификаторы облака и каталога |
| `TF_STATE_BUCKET` | имя бакета со стейтом |
| `TF_STATE_ACCESS_KEY`, `TF_STATE_SECRET_KEY` | статический ключ из шага 1 |

Логика: коммит в `main` → сборка образа с тегом `sha-xxxxxxx`. Тег `v1.0.0` →
сборка с этим тегом + `kubectl set image` + `rollout status`.

## Что сдавать

1. Ссылка на этот репозиторий (Terraform + k8s + app + workflows).
2. Скриншоты: `terraform apply` с нуля, `kubectl get nodes`, поды в `default`/`app`,
   Grafana с дашбордами, зелёный пайплайн.
3. Ссылка на приложение (внешний IP сервиса) и на Grafana с логином/паролем.

## Важно: деньги и уборка

- Купон ограничен. Ноды прерываемые, мастер региональный (не отказоустойчивый),
  диск 64 GB — это минимум по стоимости.
- После снятия скриншотов **обязательно**:

```bash
cd terraform/infra && terraform destroy
```

- Бакет со стейтом удаляется отдельно, если он больше не нужен:

```bash
cd terraform/sa-bucket && terraform destroy
```

- `terraform destroy` в `infra` удаляет кластер, ноды, сеть и registry.
  Образы в registry удалите вручную, если чистите всё под ноль.
