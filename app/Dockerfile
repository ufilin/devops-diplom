FROM nginx:1.27-alpine

# Статика тестового приложения
COPY index.html /usr/share/nginx/html/index.html

# Healthcheck для проверки живости пода
HEALTHCHECK --interval=30s --timeout=3s CMD wget -qO- http://127.0.0.1/ || exit 1

EXPOSE 80
