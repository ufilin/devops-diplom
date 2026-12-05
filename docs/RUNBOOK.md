# RUNBOOK: поднять и снести проект с нуля

Инструкция для самостоятельного выполнения. Каждый шаг — команда плюс объяснение,
зачем она нужна. Время на полный подъём: 40–50 минут (из них ~20 — создание кластера).

## 0. Что должно быть установлено

```bash
yc --version        # Yandex Cloud CLI, профиль уже настроен
terraform version   # >= 1.9
kubectl version --client
helm version
docker version
```

Доступ к облаку проверяется командой `yc config list` — должны быть `cloud-id` и `folder-id`.

## 1. Переменные окружения

```bash
export YC_CLOUD_ID=$(yc config get cloud-id)
export YC_FOLDER_ID=$(yc config get folder-id)
export YC_TOKEN=$(yc iam create-token)
```

**Зачем:** Terraform-провайдер и CLI берут идентификаторы из окружения. `YC_TOKEN` —
это IAM-токен, он живёт **12 часов** и его нужно обновлять в каждой новой вкладке
терминала. Если через полдня команды начинают падать с `Unauthorized` — просто
получите токен заново.

Проверка, что токен живой:

```bash
yc iam create-token >/dev/null && echo ok
```

## 2. Бутстрап: сервисный аккаунт и бакет для стейта (один раз)

```bash
cd terraform/sa-bucket
terraform init
terraform apply -var="cloud_id=$YC_CLOUD_ID" -var="folder_id=$YC_FOLDER_ID"
```

**Зачем:** здесь парадокс бутстрапа. Чтобы хранить стейт Terraform в облаке, нужен
бакет, а чтобы создать бакет — нужен Terraform. Поэтому первая папка создаётся
локально, «руками», и только после неё вторая папка переключается на S3-backend.

Что появится: сервисный аккаунт `diplom-terraform` с ролями `editor`, `storage.admin`
и `iam.serviceAccounts.user`, статический ключ и бакет `diplom-tfstate-ufilin`
с версионированием.

Ключи для доступа к бакету:

```bash
export AWS_ACCESS_KEY_ID=$(terraform output -raw access_key)
export AWS_SECRET_ACCESS_KEY=$(terraform output -raw secret_key)
```

**Зачем:** Terraform работает с S3 через AWS-совместимый протокол, поэтому нужны
именно `AWS_*`-переменные, хотя облако — Yandex.

## 3. Инфраструктура: сеть, кластер, ноды, registry

```bash
cd ../infra
cp backend.hcl.example backend.hcl     # если файла ещё нет
# в backend.hcl должно быть: bucket = "diplom-tfstate-ufilin"

terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

**Зачем два шага:** `init` скачивает провайдера и подключает backend (где лежит стейт),
`plan` показывает, что изменится, `apply` применяет. Смотреть в `plan` полезно:
если там появилось `destroy` на живом ресурсе — остановиться и разобраться.

Что создастся (12 ресурсов):

- сеть `diplom-net`;
- три подсети: `10.10.1.0/24` (зона a), `10.10.2.0/24` (зона d), `10.10.3.0/24` (зона e);
- сервисные аккаунты для кластера и нод;
- региональный мастер Kubernetes (три инстанса в трёх зонах);
- группа из трёх прерываемых нод `2 vCPU / 4 GB / 20% CPU / 64 GB HDD`;
- Container Registry.

**Почему ноды только в зоне `a`:** зона `d` в этом облаке отдаёт ноду, но её внешний
IP не пропускает трафик — балансировщик после этого не отвечает вообще. Проверено на
голом nginx. Зона `e` закрыта для увеличения квот.

Создание занимает 15–20 минут. Прогресс видно в выводе.

## 4. Доступ к кластеру

```bash
yc managed-kubernetes cluster get-credentials $(terraform output -raw cluster_id) --external --force
kubectl get nodes
```

**Зачем:** `get-credentials` записывает kubeconfig в `~/.kube/config`. Флаг `--external`
даёт адрес публичного эндпоинта мастера.

Ждём три ноды в статусе `Ready` (2–3 минуты после создания).

## 5. Сборка и публикация образа

```bash
export REGISTRY=$(terraform output -raw registry_url)
echo $REGISTRY        # например cr.yandex/crpXXXXXXXX/...

yc iam create-token | docker login --username iam --password-stdin cr.yandex
docker build --build-arg APP_VERSION=v1 -t $REGISTRY/incident-api:v1 ../app
docker push $REGISTRY/incident-api:v1
```

**Зачем `--username iam`:** Container Registry принимает IAM-токен как пароль,
логин при этом — слово `iam`. Ноды кластера используют сервисный аккаунт из метаданных
и могут тянуть образы из этого registry без отдельного `imagePullSecret`.

## 6. Деплой приложения

```bash
cd ..    # корень репозитория
kubectl apply -f k8s/namespace.yaml
sed "s|IMAGE_PLACEHOLDER|$REGISTRY/incident-api:v1|" k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml -f k8s/hpa.yaml -f k8s/pdb.yaml
kubectl -n app rollout status deployment/incident-api --timeout=180s
kubectl -n app get svc incident-api -w      # ждём EXTERNAL-IP
```

**Зачем `sed`:** в манифесте стоит плейсхолдер `IMAGE_PLACEHOLDER`, чтобы файл не
привязывался к конкретному registry. В CI это делает пайплайн, руками — `sed`.

Проверка:

```bash
curl -s http://<EXTERNAL-IP>/api/info
curl -s http://<EXTERNAL-IP>/healthz
```

## 7. Мониторинг

### 7.1 Зеркалирование образов (обязательно)

quay.io и ghcr.io из кластера недоступны — TLS-таймаут. Поэтому образы сначала
тянутся на машине, потом пуш в свой registry:

```bash
REG=cr.yandex/<registry_id>
IMAGES=(
  docker.io/grafana/grafana:13.3.2-distroless
  quay.io/kiwigrid/k8s-sidecar:2.14.3
  quay.io/prometheus/alertmanager:v0.35.1
  quay.io/prometheus/node-exporter:v1.13.1-distroless
  quay.io/prometheus-operator/prometheus-operator:v0.95.2
  quay.io/prometheus-operator/prometheus-config-reloader:v0.95.2
  quay.io/prometheus/prometheus:v3.16.0-distroless
  registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.20.0
)
for img in "${IMAGES[@]}"; do
  docker pull "$img"
  docker tag "$img" "$REG/${img#*/}"
  docker push "$REG/${img#*/}"
done
```

**Важно:** после полного `destroy` registry удаляется вместе с образами, поэтому
зеркалирование придётся повторить. Версии взяты из чарта — если обновите чарт,
сверьте теги через `helm template ... | grep image:`.

### 7.2 Установка стека

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade --install kube-prometheus prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace \
  --set global.imageRegistry=$REG \
  --set grafana.adminPassword='<пароль>' \
  --set grafana.service.type=LoadBalancer \
  --set prometheus.service.type=ClusterIP \
  --set alertmanager.service.type=ClusterIP \
  --set prometheus.prometheusSpec.retention=3d \
  --set prometheusOperator.admissionWebhooks.enabled=false \
  --set prometheusOperator.tls.enabled=false
```

**Зачем отключать admission webhooks:** их установка требует образа с ghcr.io,
который сюда не скачивается. Для демо вебхуки не нужны.

### 7.3 Метрики приложения и дашборд

```bash
kubectl apply -f k8s/servicemonitor.yaml
kubectl -n monitoring get svc kube-prometheus-grafana    # адрес Grafana
```

Дашборд «Incident API» импортируется из `k8s/grafana-dashboard.json`
(или создаётся руками: панели RPS, p95, открытые инциденты, 5xx).

## 8. Чек-лист «всё работает»

```bash
kubectl get nodes                                   # 3 x Ready
kubectl -n app get pods                             # 2 x Running 1/1
kubectl -n app get svc incident-api                 # есть EXTERNAL-IP
curl -s http://<IP>/api/info                        # version и commit
kubectl -n monitoring get pods | grep -v Running    # пусто
```

В браузере: приложение на `<IP>`, Grafana на своём адресе, `/docs` — OpenAPI.

## 9. Снос

```bash
cd terraform/infra
export AWS_ACCESS_KEY_ID=$(terraform -chdir=../sa-bucket output -raw access_key)
export AWS_SECRET_ACCESS_KEY=$(terraform -chdir=../sa-bucket output -raw secret_key)
terraform destroy -var="cloud_id=$YC_CLOUD_ID" -var="folder_id=$YC_FOLDER_ID"
```

**Порядок важен:** сначала `terraform destroy`, потом уборка того, что создано руками.

**Перед сносом отключите CI** (`Settings → Actions` или `gh workflow disable app-ci`).
Иначе любой коммит в `main` пересоберёт образ и снова зальёт его в registry, и
`destroy` не сможет удалить registry с сообщением «Registry is not empty».

Статический IP создавался вне Terraform — его нужно удалить отдельно:

```bash
yc vpc address list
yc vpc address delete <id>
```

Проверка, что всё ушло:

```bash
yc managed-kubernetes cluster list    # пусто
yc compute instance list             # пусто
yc vpc network list                  # нет diplom-net
```

**Что остаётся:** бакет со стейтом и сервисный аккаунт (стоят копейки). Они нужны,
чтобы в следующий раз не проходить шаг 2. Если сносим всё под ноль:

```bash
cd terraform/sa-bucket && terraform destroy -var="cloud_id=$YC_CLOUD_ID" -var="folder_id=$YC_FOLDER_ID"
```

**Но:** вместе с бакетом удалится и стейт. После этого поднимать заново придётся
с шага 2, и старый стейт не восстановить.

## 10. Грабли, на которые мы уже наступали

| Симптом | Причина | Что делать |
|---|---|---|
| `zone ru-central1-b is disabled` | зона закрыта для новых кластеров | использовать a/d/e |
| Ноды в `PROVISIONING`, инстансов нет | квота дисков меньше 64 ГБ | поднять квоту `compute.hddDisks.size.ru-central1-a` |
| Балансировщик отдаёт таймаут, приложение внутри работает | нода в зоне `d` без внешнего NAT | держать ноды в зоне `a` |
| `ImagePullBackOff` на quay.io / ghcr.io | TLS-таймаут из кластера | зеркалировать образы в свой registry |
| Terraform: `one of 'token' or 'service_account_key_file'` | не передана авторизация | `YC_TOKEN` или `YC_SERVICE_ACCOUNT_KEY_FILE` |
| `terraform apply` падает на versioning бакета | у SA нет `storage.admin` | добавить роль |
| В CI пустой `needs.build.outputs.image` | outputs не доехали | собирать имя образа в job деплоя |
| `if:` на уровне job игнорирует `env` | так работает GitHub Actions | переносить условие на шаги |
