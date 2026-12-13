from flask import Flask, jsonify
import os
import time
import threading
import boto3
import psycopg2

app = Flask(__name__)

# ============================================================
# Secure runtime secret retrieval (replaces DB_PASSWORD env var).
#
# The database password is NEVER read from an environment
# variable, a mounted file written by Jenkins, or a Docker image
# layer. Instead this process calls AWS Secrets Manager directly,
# authenticated via the EC2 instance's IAM role (reached through
# IMDSv2 automatically by boto3 - no credentials are configured
# here at all). Only two non-secret values are needed from the
# environment: which secret to read (its ARN) and which region
# it lives in.
#
# The fetched value is cached in this process's memory only (never
# written to disk) and refreshed periodically, so a credential
# rotation in Secrets Manager is picked up without an application
# redeploy.
# ============================================================

DB_SECRET_ARN = os.getenv("DB_SECRET_ARN")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
SECRET_CACHE_TTL_SECONDS = int(os.getenv("DB_SECRET_CACHE_TTL_SECONDS", "300"))

_secrets_client = boto3.client("secretsmanager", region_name=AWS_REGION)
_secret_cache = {"value": None, "fetched_at": 0.0}
_secret_lock = threading.Lock()


def _fetch_db_secret():
    """Fetch {username, password} from Secrets Manager, with a short
    in-memory cache so every request doesn't make an API call. Never
    logs, returns, or persists the raw response - only the two fields
    we need are kept, and only in memory."""
    if not DB_SECRET_ARN:
        raise RuntimeError(
            "DB_SECRET_ARN is not set - the application has no way to "
            "locate its database credentials. This must be supplied as "
            "a non-secret environment variable."
        )

    now = time.monotonic()
    with _secret_lock:
        cached = _secret_cache["value"]
        if cached is not None and (now - _secret_cache["fetched_at"]) < SECRET_CACHE_TTL_SECONDS:
            return cached

        response = _secrets_client.get_secret_value(SecretId=DB_SECRET_ARN)
        secret_string = response["SecretString"]
        import json
        parsed = json.loads(secret_string)
        value = {"username": parsed["username"], "password": parsed["password"]}

        _secret_cache["value"] = value
        _secret_cache["fetched_at"] = now
        # `response`, `secret_string`, and `parsed` fall out of scope
        # here and are not retained anywhere else in the process.
        return value


def get_db_connection():
    creds = _fetch_db_secret()
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "postgres"),
        database=os.getenv("DB_NAME", "usersdb"),
        user=creds["username"],
        password=creds["password"],
        port=int(os.getenv("DB_PORT", "5432")),
        connect_timeout=5,
    )


@app.route("/health")
def health():
    # Liveness only: confirms the Flask process itself is up and able
    # to respond. Deliberately does NOT touch the database - a slow or
    # unreachable database should not make an orchestrator think the
    # process itself is dead and kill/restart it. Use /ready for that.
    return jsonify({"status": "ok"})


@app.route("/ready")
def ready():
    # Readiness: confirms the application can actually reach and query
    # PostgreSQL right now. This is the check the deployment pipeline
    # should use before declaring "Database Status: READY" - a /health
    # 200 proves nothing about the database.
    try:
        conn = get_db_connection()
        try:
            cursor = conn.cursor()
            cursor.execute("SELECT 1;")
            cursor.fetchone()
            cursor.close()
        finally:
            conn.close()
        return jsonify({"status": "ok", "database": "reachable"}), 200
    except Exception:
        # Deliberately generic: never return the exception's own
        # message/args, which can contain the connection string, host,
        # username, or (for some driver errors) fragments of the DSN
        # that include credential-adjacent detail. Only a fixed,
        # non-descriptive string is ever returned to the caller.
        return jsonify({"status": "error", "database": "unreachable"}), 503


@app.route("/users")
def users():
    conn = get_db_connection()
    cursor = conn.cursor()

    cursor.execute("SELECT id, name, email FROM users;")
    rows = cursor.fetchall()

    cursor.close()
    conn.close()

    users_list = []

    for row in rows:
        users_list.append({
            "id": row[0],
            "name": row[1],
            "email": row[2]
        })

    return jsonify(users_list)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
