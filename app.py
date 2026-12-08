from flask import Flask
import os, random

app = Flask(__name__)
FAIL_RATE = float(os.environ.get("FAIL_RATE", "0"))

@app.route("/")
def home():
    if random.random() < FAIL_RATE:
        return "simulated failure\n", 500
    return f"Hello from {os.environ.get('APP_ENV', 'local')} (uid={os.getuid()})\n"

@app.route("/healthz")
def health():
    return "ok", 200