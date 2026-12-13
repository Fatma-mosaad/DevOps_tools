FROM python:3.12-alpine

WORKDIR /app

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# Hardening (section 13): run as a non-root, unprivileged user rather
# than the container default root. The app needs no root capability -
# it only binds to 5000 (non-privileged) and talks outbound to
# Postgres/Secrets Manager.
RUN addgroup -S appgroup && adduser -S appuser -G appgroup
USER appuser

EXPOSE 5000

CMD ["gunicorn", "--bind", "0.0.0.0:5000", "app:app"]
