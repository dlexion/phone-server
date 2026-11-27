import requests
import json
import time
import os
import sys
import base64
from dotenv import load_dotenv

HOME_DIR = os.getenv("HOME", "/data/data/com.termux/files/home")
BOOT_SECRETS_FILE = os.path.join(HOME_DIR, "phone-server", ".secrets", "boot.env")
SERVICE_SECRETS_FILE = os.path.join(HOME_DIR, "phone-server", ".secrets", "qingping.env")
load_dotenv(BOOT_SECRETS_FILE)
load_dotenv(SERVICE_SECRETS_FILE)

CLIENT_ID = os.getenv("QINGPING_CLIENT_ID")
CLIENT_SECRET = os.getenv("QINGPING_CLIENT_SECRET")

TOKEN_URL = "https://oauth.cleargrass.com/oauth2/token"
DATA_URL = "https://apis.cleargrass.com/v1/apis/devices"

DATA_DIR = os.path.join(os.path.expandvars(os.getenv("DATA_DIR", HOME_DIR)), "qingping")
PUBLIC_DIR = os.path.join(DATA_DIR, "public")
os.makedirs(PUBLIC_DIR, exist_ok=True)

TOKEN_CACHE_FILE = os.path.join(DATA_DIR, "token_cache.json")
OUTPUT_DATA_FILE = os.path.join(PUBLIC_DIR, "air_data.json")

REQUEST_TIMEOUT = (10, 20)
MAX_RETRIES = 3
BACKOFF_BASE_SECONDS = 2
RETRYABLE_STATUS_CODES = {429, 500, 502, 503, 504}
STALE_THRESHOLD_SECONDS = 5400


def ts_now():
    """Return the current local timestamp formatted for logs."""
    return time.strftime("%Y-%m-%d %H:%M:%S")


def log(level, message):
    """Print a timestamped log line."""
    print(f"[{ts_now()}] {level}: {message}", flush=True)


def atomic_write_json(path, data, **dump_kwargs):
    """Write JSON atomically via a temporary file in the target directory."""
    tmp_path = f"{path}.tmp"
    try:
        with open(tmp_path, "w", encoding="utf-8") as f:
            json.dump(data, f, **dump_kwargs)
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass
        raise


def request_with_retry(method, url, label, **kwargs):
    """Perform an HTTP request with exponential backoff on transient failures."""
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            response = requests.request(method, url, timeout=REQUEST_TIMEOUT, **kwargs)
            if response.status_code in RETRYABLE_STATUS_CODES:
                response.raise_for_status()
            return response
        except (
            requests.exceptions.Timeout,
            requests.exceptions.SSLError,
            requests.exceptions.ConnectionError,
            requests.exceptions.HTTPError,
        ) as exc:
            is_non_retryable_http = (
                isinstance(exc, requests.exceptions.HTTPError)
                and (exc.response is None or exc.response.status_code not in RETRYABLE_STATUS_CODES)
            )
            if attempt == MAX_RETRIES or is_non_retryable_http:
                raise
            delay = BACKOFF_BASE_SECONDS * (2 ** (attempt - 1))
            log("Warn", f"{label} attempt {attempt}/{MAX_RETRIES} failed ({exc}); retrying in {delay}s")
            time.sleep(delay)


def get_access_token(force_refresh=False):
    """Return an OAuth access token and whether it came from the local cache."""
    if not force_refresh and os.path.exists(TOKEN_CACHE_FILE):
        try:
            with open(TOKEN_CACHE_FILE, "r", encoding="utf-8") as f:
                cache = json.load(f)
                cached_token = cache.get("access_token")
                if cached_token and time.time() < (cache.get("expires_at", 0) - 60):
                    return cached_token, True
        except Exception as e:
            log("Warn", f"Error reading token cache: {e}")

    auth_string = f"{CLIENT_ID}:{CLIENT_SECRET}"
    base64_encoded = base64.b64encode(auth_string.encode("utf-8")).decode("utf-8")

    headers = {
        "Authorization": f"Basic {base64_encoded}",
        "Content-Type": "application/x-www-form-urlencoded",
    }

    payload = {
        "grant_type": "client_credentials",
        "scope": "device_full_access",
    }

    response = request_with_retry(
        "POST", TOKEN_URL, "oauth.cleargrass.com", headers=headers, data=payload
    )
    response.raise_for_status()

    token_data = response.json()
    new_token = token_data["access_token"]
    expires_in = token_data.get("expires_in", 7200)

    cache_data = {
        "access_token": new_token,
        "expires_at": time.time() + expires_in,
    }
    atomic_write_json(TOKEN_CACHE_FILE, cache_data)

    return new_token, False


def fetch_sensor_data(token):
    """Fetch the latest device measurement payload from the Cleargrass API."""
    headers = {"Authorization": f"Bearer {token}"}
    current_timestamp = int(time.time() * 1000)
    params = {"timestamp": current_timestamp}

    response = request_with_retry(
        "GET", DATA_URL, "apis.cleargrass.com", headers=headers, params=params
    )
    response.raise_for_status()

    data_json = response.json()
    devices = data_json.get("devices", [])

    if not devices:
        raise ValueError("No sensors found in server response.")

    return devices[0].get("data", {})


def format_measurement_time(raw_data):
    """Extract and format the sensor's measurement timestamp and age in seconds."""
    ts_obj = raw_data.get("timestamp")
    raw_ts = ts_obj.get("value") if isinstance(ts_obj, dict) else None
    if isinstance(raw_ts, bool) or not isinstance(raw_ts, (int, float)) or raw_ts <= 0:
        return time.strftime("%H:%M"), None, None

    ts_sec = raw_ts / 1000.0 if raw_ts > 1e12 else float(raw_ts)
    now_sec = time.time()
    measured_local = time.localtime(ts_sec)
    now_local = time.localtime(now_sec)
    age_seconds = max(0, int(now_sec - ts_sec))

    if (measured_local.tm_year, measured_local.tm_mon, measured_local.tm_mday) == (
        now_local.tm_year,
        now_local.tm_mon,
        now_local.tm_mday,
    ):
        display = time.strftime("%H:%M", measured_local)
    else:
        display = time.strftime("%Y-%m-%d %H:%M", measured_local)

    measured_iso = time.strftime("%Y-%m-%d %H:%M:%S", measured_local)
    return display, measured_iso, age_seconds


def main():
    try:
        if not CLIENT_ID or not CLIENT_SECRET:
            raise ValueError("QINGPING_CLIENT_ID and QINGPING_CLIENT_SECRET must be set")
        token, from_cache = get_access_token()

        try:
            raw_data = fetch_sensor_data(token)
        except requests.exceptions.HTTPError as e:
            if from_cache and e.response is not None and e.response.status_code == 401:
                log("Warn", "Cached access token rejected with 401; refreshing token")
                token, _ = get_access_token(force_refresh=True)
                raw_data = fetch_sensor_data(token)
            else:
                raise

        if not raw_data or "temperature" not in raw_data:
            raise ValueError("API returned empty or invalid data structure")

        temp = raw_data.get("temperature", {}).get("value", "N/A")
        co2 = raw_data.get("co2", {}).get("value", "N/A")
        hum = raw_data.get("humidity", {}).get("value", "N/A")
        pm25 = raw_data.get("pm25", {}).get("value", "N/A")
        pm10 = raw_data.get("pm10", {}).get("value", "N/A")

        if temp is None or co2 is None:
            raise ValueError("Essential sensor values are None")

        updated_display, measured_iso, age_seconds = format_measurement_time(raw_data)
        if age_seconds is not None and age_seconds > STALE_THRESHOLD_SECONDS:
            log("Warn", f"Sensor data is stale (measured_at={measured_iso}, age={age_seconds // 60}m)")

        result = {
            "temperature": f"{temp} °C",
            "co2": f"{co2} ppm",
            "humidity": f"{hum} %",
            "pm25": f"{pm25} µg/m³",
            "pm10": f"{pm10} µg/m³",
            "updated": updated_display,
        }

        atomic_write_json(OUTPUT_DATA_FILE, result, ensure_ascii=False, indent=2)

        log("Success", f"{result}")

    except Exception as e:
        log("Error", f"{e}")
        sys.exit(1)


if __name__ == "__main__":
    main()