#!/usr/bin/env python3
"""Zero-dependency MyHarvia (Xenio WiFi) cloud API helper for SaunaBar Omarchy plugin.

Uses Python 3 stdlib only (urllib, hashlib, hmac, json, base64, subprocess).
Credentials and refresh tokens are stored with 0600 permissions in
~/.config/saunabar/credentials.json.
"""

from __future__ import annotations

import base64
import datetime
import hashlib
import hmac
import json
import os
import secrets
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

MYHARVIA_BASE_URL = "https://prod.myharvia-cloud.net"
MYHARVIA_REGION = "eu-west-1"
ENDPOINTS = ("users", "device", "events", "data")

# AWS Cognito SRP-6a 3072-bit prime & generator (RFC 5054 / amazon-cognito-identity-js)
N_HEX = (
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1"
    "29024E088A67CC74020BBEA63B139B22514A08798E3404DD"
    "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245"
    "E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"
    "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D"
    "C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"
    "83655D23DCA3AD961C62F356208552BB9ED529077096966D"
    "670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"
    "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9"
    "DE2BCBF6955817183995497CEA956AE515D2261898FA0510"
    "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64"
    "ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7"
    "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B"
    "F12FFA06D98A0864D87602733EC86A64521F2B18177B200C"
    "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31"
    "43DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF"
)
G_INT = 2
BIG_N = int(N_HEX, 16)
INFO_BITS = b"Caldera Derived Key"
WEEKDAYS = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

# Xenio statusCodes bitmask
STATUS_BIT_DOOR = 1 << 1
STATUS_BIT_REMOTE_ALLOWED = 1 << 3
STATUS_BIT_TARGET_REACHED = 1 << 5
STATUS_BIT_HEAT_DEMAND = 1 << 8
STATUS_BIT_LIGHT = 1 << 11

CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")) / "saunabar"
CREDS_FILE = CONFIG_DIR / "credentials.json"
CACHE_FILE = CONFIG_DIR / "endpoints-cache.json"
HISTORY_FILE = CONFIG_DIR / "history.json"

HEATUP_WINDOW_SEC = 15 * 60
HEATUP_MIN_SPAN_SEC = 60
HEATUP_MIN_RISE_C = 0.5
HEATUP_MIN_RATE_C_PER_MIN = 0.15
HEATUP_MAX_EST_MIN = 180


# ---------------------------------------------------------------------------
# AWS Cognito SRP-6a (pure Python stdlib)
# ---------------------------------------------------------------------------

def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().zfill(64)


def hex_hash(hex_str: str) -> str:
    return sha256_hex(bytes.fromhex(hex_str))


def pad_hex(val: int | str) -> str:
    h = f"{val:x}" if isinstance(val, int) else val
    if len(h) % 2 == 1:
        h = "0" + h
    elif h and h[0] in "89ABCDEFabcdef":
        h = "00" + h
    return h


def compute_hkdf(ikm: bytes, salt: bytes) -> bytes:
    prk = hmac.new(salt, ikm, hashlib.sha256).digest()
    return hmac.new(prk, INFO_BITS + b"\x01", hashlib.sha256).digest()[:16]


def cognito_timestamp(dt: datetime.datetime | None = None) -> str:
    now = dt or datetime.datetime.now(datetime.timezone.utc)
    return (
        f"{WEEKDAYS[now.weekday()]} {MONTHS[now.month - 1]} {now.day:d} "
        f"{now.hour:02d}:{now.minute:02d}:{now.second:02d} UTC {now.year:d}"
    )


def compute_password_claim_signature(
    pool_name: str,
    user_id_for_srp: str,
    password: str,
    small_a: int,
    large_a: int,
    srp_b_hex: str,
    salt_hex: str,
    secret_block_b64: str,
    timestamp: str,
) -> str:
    val_k = int(hex_hash("00" + N_HEX + "02"), 16)
    server_b = int(srp_b_hex, 16)
    u = int(hex_hash(pad_hex(large_a) + pad_hex(server_b)), 16)
    if u == 0:
        raise RuntimeError("SRP u cannot be zero")

    up_hash = sha256_hex(f"{pool_name}{user_id_for_srp}:{password}".encode("utf-8"))
    x = int(hex_hash(pad_hex(salt_hex) + up_hash), 16)
    g_pow_x = pow(G_INT, x, BIG_N)
    s_base = (server_b - val_k * g_pow_x) % BIG_N
    s_val = pow(s_base, small_a + u * x, BIG_N)

    hkdf = compute_hkdf(bytes.fromhex(pad_hex(s_val)), bytes.fromhex(pad_hex(f"{u:x}")))
    secret_block = base64.b64decode(secret_block_b64)
    msg = (
        pool_name.encode("utf-8")
        + user_id_for_srp.encode("utf-8")
        + secret_block
        + timestamp.encode("utf-8")
    )
    return base64.b64encode(hmac.new(hkdf, msg, hashlib.sha256).digest()).decode("utf-8")


def jwt_exp(token: str) -> float:
    try:
        payload = token.split(".")[1]
        payload += "=" * (-len(payload) % 4)
        claims = json.loads(base64.urlsafe_b64decode(payload))
        return float(claims.get("exp", 0))
    except Exception:
        return 0.0


# ---------------------------------------------------------------------------
# HTTP / Cognito / GraphQL Client
# ---------------------------------------------------------------------------

def http_json(url: str, payload: dict[str, Any] | None = None, headers: dict[str, str] | None = None) -> dict[str, Any]:
    hdrs = {"User-Agent": "SaunaBar-Omarchy/1.0"}
    if headers:
        hdrs.update(headers)
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        hdrs.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url, data=data, headers=hdrs, method="POST" if data is not None else "GET")
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        body = err.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(body)
            err_type = str(parsed.get("__type", "")).split("#")[-1]
            msg = parsed.get("message") or parsed.get("Message") or body
            if err.code in (401, 403):
                raise PermissionError(f"Unauthorized: {msg}") from err
            raise RuntimeError(f"{err_type}: {msg}" if err_type else msg) from err
        except json.JSONDecodeError:
            if err.code in (401, 403):
                raise PermissionError(f"HTTP {err.code}") from err
            raise RuntimeError(f"HTTP {err.code}: {body[:200]}") from err
    except urllib.error.URLError as err:
        raise RuntimeError(f"Network error: {err.reason}") from err


def discover_endpoints() -> dict[str, Any]:
    if CACHE_FILE.exists():
        try:
            cached = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
            if time.time() - cached.get("_ts", 0) < 86400 and all(k in cached for k in ENDPOINTS):
                return cached
        except Exception:
            pass

    resolved: dict[str, Any] = {"_ts": time.time()}
    for ep in ENDPOINTS:
        resolved[ep] = http_json(f"{MYHARVIA_BASE_URL}/{ep}/endpoint")

    try:
        CONFIG_DIR.mkdir(parents=True, exist_ok=True)
        CACHE_FILE.write_text(json.dumps(resolved), encoding="utf-8")
    except Exception:
        pass
    return resolved


def cognito_post(target: str, body: dict[str, Any]) -> dict[str, Any]:
    url = f"https://cognito-idp.{MYHARVIA_REGION}.amazonaws.com/"
    return http_json(
        url,
        payload=body,
        headers={
            "Content-Type": "application/x-amz-json-1.1",
            "X-Amz-Target": target,
        },
    )


def cognito_sign_in(email: str, password: str, user_pool_id: str, client_id: str) -> dict[str, str]:
    pool_name = user_pool_id.split("_", 1)[1] if "_" in user_pool_id else user_pool_id
    small_a = int.from_bytes(secrets.token_bytes(128), "big") % BIG_N
    large_a = pow(G_INT, small_a, BIG_N)

    init_res = cognito_post(
        "AWSCognitoIdentityProviderService.InitiateAuth",
        {
            "AuthFlow": "USER_SRP_AUTH",
            "ClientId": client_id,
            "AuthParameters": {
                "USERNAME": email,
                "SRP_A": f"{large_a:x}",
            },
        },
    )

    if init_res.get("ChallengeName") != "PASSWORD_VERIFIER":
        raise RuntimeError(f"Unsupported sign-in challenge: {init_res.get('ChallengeName')}")

    params = init_res["ChallengeParameters"]
    internal_username = params.get("USERNAME", email)
    ts = cognito_timestamp()
    sig = compute_password_claim_signature(
        pool_name=pool_name,
        user_id_for_srp=params["USER_ID_FOR_SRP"],
        password=password,
        small_a=small_a,
        large_a=large_a,
        srp_b_hex=params["SRP_B"],
        salt_hex=params["SALT"],
        secret_block_b64=params["SECRET_BLOCK"],
        timestamp=ts,
    )

    respond_body: dict[str, Any] = {
        "ClientId": client_id,
        "ChallengeName": "PASSWORD_VERIFIER",
        "ChallengeResponses": {
            "USERNAME": internal_username,
            "TIMESTAMP": ts,
            "PASSWORD_CLAIM_SECRET_BLOCK": params["SECRET_BLOCK"],
            "PASSWORD_CLAIM_SIGNATURE": sig,
        },
    }
    if "Session" in init_res:
        respond_body["Session"] = init_res["Session"]

    res = cognito_post("AWSCognitoIdentityProviderService.RespondToAuthChallenge", respond_body)
    auth = res.get("AuthenticationResult")
    if not auth:
        raise RuntimeError("Missing AuthenticationResult from Cognito")
    return {
        "idToken": auth["IdToken"],
        "accessToken": auth["AccessToken"],
        "refreshToken": auth.get("RefreshToken", ""),
    }


def cognito_refresh(refresh_token: str, client_id: str) -> dict[str, str]:
    res = cognito_post(
        "AWSCognitoIdentityProviderService.InitiateAuth",
        {
            "AuthFlow": "REFRESH_TOKEN_AUTH",
            "ClientId": client_id,
            "AuthParameters": {"REFRESH_TOKEN": refresh_token},
        },
    )
    auth = res.get("AuthenticationResult")
    if not auth:
        raise RuntimeError("Failed to refresh token")
    return {
        "idToken": auth["IdToken"],
        "accessToken": auth["AccessToken"],
        "refreshToken": auth.get("RefreshToken") or refresh_token,
    }


# ---------------------------------------------------------------------------
# Credential Storage (0600)
# ---------------------------------------------------------------------------

def load_creds() -> dict[str, Any] | None:
    if not CREDS_FILE.exists():
        return None
    try:
        return json.loads(CREDS_FILE.read_text(encoding="utf-8"))
    except Exception:
        return None


def save_creds(data: dict[str, Any]) -> None:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(CONFIG_DIR, 0o700)
    tmp = CREDS_FILE.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(data, fh)
    os.replace(tmp, CREDS_FILE)
    os.chmod(CREDS_FILE, 0o600)


def ensure_id_token(endpoints: dict[str, Any], force_refresh: bool = False) -> tuple[str, dict[str, Any]]:
    creds = load_creds()
    if not creds or not creds.get("email"):
        raise PermissionError("Not signed in")

    id_token = creds.get("idToken", "")
    if not force_refresh and id_token and jwt_exp(id_token) - time.time() > 120:
        return id_token, creds

    user_pool_id = endpoints["users"]["userPoolId"]
    client_id = endpoints["users"]["clientId"]

    tokens = None
    if creds.get("refreshToken"):
        try:
            tokens = cognito_refresh(creds["refreshToken"], client_id)
        except Exception:
            tokens = None

    if tokens is None:
        if not creds.get("password"):
            raise PermissionError("Session expired — please sign in again.")
        tokens = cognito_sign_in(creds["email"], creds["password"], user_pool_id, client_id)

    creds.update(tokens)
    save_creds(creds)
    return creds["idToken"], creds


def graphql(endpoints: dict[str, Any], service: str, operation_name: str, query: str, variables: dict[str, Any] | None = None) -> dict[str, Any]:
    url = endpoints[service]["endpoint"]
    body = {
        "operationName": operation_name,
        "variables": variables or {},
        "query": query,
    }
    for attempt in range(2):
        token, _ = ensure_id_token(endpoints, force_refresh=(attempt == 1))
        try:
            res = http_json(url, payload=body, headers={"authorization": token})
        except PermissionError:
            if attempt == 0:
                continue
            raise
        if "errors" in res and res["errors"]:
            msg = res["errors"][0].get("message", "GraphQL error")
            if "Unauthorized" in msg and attempt == 0:
                continue
            raise RuntimeError(msg)
        return res.get("data") or {}
    raise RuntimeError("GraphQL request failed")


# ---------------------------------------------------------------------------
# Device Normalization
# ---------------------------------------------------------------------------

def to_bool(val: Any) -> bool:
    if isinstance(val, bool):
        return val
    if isinstance(val, (int, float)):
        return val != 0
    if isinstance(val, str):
        return val.lower() in ("1", "true", "on")
    return False


def parse_device(device_id: str, state: dict[str, Any], telemetry: dict[str, Any]) -> dict[str, Any]:
    display_name = state.get("displayName") or "My Sauna"
    active = to_bool(state.get("active", 0))

    light_raw = state.get("light", 0)
    if isinstance(light_raw, dict):
        light_raw = light_raw.get("on", False)
    lights_on = to_bool(light_raw)
    if "lightOn" in telemetry:
        lights_on = to_bool(telemetry["lightOn"])

    has_fan = "fan" in state or "fanOn" in telemetry
    fan_raw = state.get("fan", 0)
    if isinstance(fan_raw, dict):
        fan_raw = fan_raw.get("on", False)
    fan_on = to_bool(fan_raw)
    if "fanOn" in telemetry:
        fan_on = to_bool(telemetry["fanOn"])

    target_temp = telemetry.get("targetTemp", state.get("targetTemp", 80))
    try:
        target_temp_c = int(round(float(target_temp)))
    except (TypeError, ValueError):
        target_temp_c = 80

    current_temp_c = None
    if "temperature" in telemetry and telemetry["temperature"] is not None:
        try:
            current_temp_c = float(telemetry["temperature"])
        except (TypeError, ValueError):
            current_temp_c = None

    humidity = telemetry.get("humidity")
    heat_on = to_bool(telemetry.get("heatOn", False))
    rem = telemetry.get("remainingTime", telemetry.get("autoOffTime", 0))
    try:
        remaining_min = int(rem or 0)
    except (TypeError, ValueError):
        remaining_min = 0

    status_codes = state.get("statusCodes")
    status_int = None
    if status_codes is not None:
        try:
            status_int = int(status_codes)
        except (TypeError, ValueError):
            status_int = None

    door_open = None
    remote_allowed = None
    target_reached_bit = False
    heat_demand_bit = False

    if status_int is not None:
        door_open = bool(status_int & STATUS_BIT_DOOR)
        remote_allowed = bool(status_int & STATUS_BIT_REMOTE_ALLOWED)
        target_reached_bit = bool(status_int & STATUS_BIT_TARGET_REACHED)
        heat_demand_bit = bool(status_int & STATUS_BIT_HEAT_DEMAND)

    if "doorOpen" in state:
        door_open = to_bool(state["doorOpen"])
    if "doorOpen" in telemetry:
        door_open = to_bool(telemetry["doorOpen"])

    is_target_reached = bool(
        active and (target_reached_bit or (current_temp_c is not None and current_temp_c >= target_temp_c))
    )
    is_heating = bool(active and (not is_target_reached) and (heat_demand_bit or heat_on))

    start_block_reason = None
    if door_open is True:
        start_block_reason = "Sauna door is open — close the door and re-arm remote start on the wall panel."
    elif remote_allowed is False:
        start_block_reason = "Remote start isn't armed — press the remote button on the wall panel."

    return {
        "id": device_id,
        "displayName": display_name,
        "active": active,
        "heatOn": heat_on,
        "lightsOn": lights_on,
        "fanOn": fan_on,
        "hasFan": has_fan,
        "currentTempC": current_temp_c,
        "targetTempC": target_temp_c,
        "humidity": int(humidity) if isinstance(humidity, (int, float)) else None,
        "remainingTimeMinutes": remaining_min if active else 0,
        "doorOpen": door_open,
        "remoteStartAllowed": remote_allowed,
        "isHeating": is_heating,
        "isTargetReached": is_target_reached,
        "startBlockReason": start_block_reason,
        "statusHex": f"0x{status_int:X}" if status_int is not None else None,
        "wifiRSSI": telemetry.get("wifiRSSI"),
        "firmwareVersion": state.get("fwVersion") or state.get("swVersion"),
        "lastUpdated": int(time.time()),
    }


def extract_device_ids(tree_json: str) -> list[str]:
    try:
        tree = json.loads(tree_json)
    except Exception:
        return []
    ids: list[str] = []
    if isinstance(tree, list) and tree:
        for entry in tree[0].get("c", []):
            name = (entry.get("i") or {}).get("name") or entry.get("deviceId")
            if isinstance(name, str) and name not in ids:
                ids.append(name)
    if ids:
        return ids

    def walk(node: Any) -> None:
        if isinstance(node, dict):
            dev_id = node.get("deviceId")
            if isinstance(dev_id, str) and dev_id not in ids:
                ids.append(dev_id)
            name = node.get("name")
            if isinstance(name, str) and "-" in name and name not in ids:
                ids.append(name)
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(tree)
    return ids


def load_history() -> dict[str, list[list[float]]]:
    if not HISTORY_FILE.exists():
        return {}
    try:
        raw = json.loads(HISTORY_FILE.read_text(encoding="utf-8"))
        return raw if isinstance(raw, dict) else {}
    except Exception:
        return {}


def save_history(history: dict[str, list[list[float]]]) -> None:
    try:
        CONFIG_DIR.mkdir(parents=True, exist_ok=True)
        HISTORY_FILE.write_text(json.dumps(history), encoding="utf-8")
    except Exception:
        pass


def update_and_estimate_heatup(
    history: dict[str, list[list[float]]],
    device: dict[str, Any],
    now: float | None = None,
) -> dict[str, Any]:
    """Record a heating sample and compute linear-regression ETA to target temp."""
    ts = time.time() if now is None else now
    dev_id = device["id"]
    active = bool(device.get("active"))
    temp_c = device.get("currentTempC")

    if not active:
        history.pop(dev_id, None)
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    samples = [s for s in (history.get(dev_id) or []) if ts - HEATUP_WINDOW_SEC <= s[0] <= ts]
    if temp_c is not None:
        if not samples or (ts - samples[-1][0] >= 15) or abs(float(temp_c) - samples[-1][1]) >= 0.1:
            samples.append([ts, float(temp_c)])
    if len(samples) > 60:
        samples = samples[-60:]
    history[dev_id] = samples

    if device.get("isTargetReached") or temp_c is None:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    remaining_c = float(device.get("targetTempC", 80)) - float(temp_c)
    if remaining_c <= 0 or len(samples) < 2:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    span_sec = samples[-1][0] - samples[0][0]
    net_rise = samples[-1][1] - samples[0][1]
    if span_sec < HEATUP_MIN_SPAN_SEC or net_rise < HEATUP_MIN_RISE_C:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    t0 = samples[0][0]
    xs = [(s[0] - t0) / 60.0 for s in samples]
    ys = [s[1] for s in samples]
    n = float(len(samples))
    mean_x = sum(xs) / n
    mean_y = sum(ys) / n
    num = sum((xs[i] - mean_x) * (ys[i] - mean_y) for i in range(len(samples)))
    den = sum((xs[i] - mean_x) ** 2 for i in range(len(samples)))
    if den <= 0:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    slope = num / den
    if slope < HEATUP_MIN_RATE_C_PER_MIN:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    minutes = remaining_c / slope
    if minutes > HEATUP_MAX_EST_MIN:
        return {"estimatedMinutesToReady": None, "estimatedReadyAt": None, "heatingRateCPerMin": None}

    rounded_min = max(1, int(round(minutes)))
    return {
        "estimatedMinutesToReady": rounded_min,
        "estimatedReadyAt": int(ts + rounded_min * 60),
        "heatingRateCPerMin": round(slope, 3),
    }


def fetch_status() -> dict[str, Any]:
    op_available = shutil.which("op") is not None
    creds = load_creds()
    if not creds or not creds.get("email"):
        return {
            "ok": True,
            "signedIn": False,
            "email": "",
            "devices": [],
            "onePasswordAvailable": op_available,
        }

    endpoints = discover_endpoints()
    tree_data = graphql(endpoints, "device", "Query", "query Query {\n  getDeviceTree\n}\n")
    device_ids = extract_device_ids(tree_data.get("getDeviceTree", "[]"))

    history = load_history()
    devices = []
    for dev_id in device_ids:
        state_res = graphql(
            endpoints,
            "device",
            "Query",
            "query Query($deviceId: ID!) {\n  getDeviceState(deviceId: $deviceId) {\n    desired\n    reported\n    timestamp\n  }\n}\n",
            {"deviceId": dev_id},
        )
        reported_raw = (state_res.get("getDeviceState") or {}).get("reported") or "{}"
        state = json.loads(reported_raw) if isinstance(reported_raw, str) else {}

        data_res = graphql(
            endpoints,
            "data",
            "Query",
            "query Query($deviceId: String!) {\n  getLatestData(deviceId: $deviceId) {\n    deviceId\n    timestamp\n    type\n    data\n  }\n}\n",
            {"deviceId": dev_id},
        )
        latest = data_res.get("getLatestData") or {}
        tele_raw = latest.get("data") or "{}"
        telemetry = json.loads(tele_raw) if isinstance(tele_raw, str) else {}
        if latest.get("timestamp") is not None:
            telemetry["timestamp"] = latest["timestamp"]

        dev = parse_device(dev_id, state, telemetry)
        dev.update(update_and_estimate_heatup(history, dev))
        devices.append(dev)

    save_history(history)

    return {
        "ok": True,
        "signedIn": True,
        "email": creds.get("email", ""),
        "devices": devices,
        "onePasswordAvailable": op_available,
    }


# ---------------------------------------------------------------------------
# 1Password CLI Integration (`op`)
# ---------------------------------------------------------------------------

def filter_harvia_op_items(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    normalized = []
    for raw in items:
        item_id = raw.get("id")
        title = raw.get("title")
        if not item_id or not title:
            continue
        vault = raw.get("vault") or {}
        urls = [u.get("href", "") for u in (raw.get("urls") or []) if isinstance(u, dict)]
        normalized.append(
            {
                "id": item_id,
                "vaultId": vault.get("id") or "",
                "vaultName": vault.get("name") or "",
                "title": title,
                "usernameHint": raw.get("additional_information") or "",
                "urls": urls,
            }
        )

    harvia = [
        i
        for i in normalized
        if "harvia" in " ".join([i["title"], i["usernameHint"], *i["urls"]]).lower()
    ]
    if harvia:
        harvia.sort(key=lambda i: (0 if "myharvia" in i["title"].lower() else 1, i["title"].lower()))
        return harvia

    return [
        i
        for i in normalized
        if "sauna" in " ".join([i["title"], *i["urls"]]).lower()
    ]


def parse_op_credentials(item_json: dict[str, Any]) -> tuple[str, str]:
    fields = item_json.get("fields") or []
    email = None
    password = None
    for f in fields:
        val = f.get("value")
        if not val:
            continue
        purpose = str(f.get("purpose") or "").upper()
        if purpose == "USERNAME" and email is None:
            email = val
        elif purpose == "PASSWORD" and password is None:
            password = val

    for f in fields:
        val = f.get("value")
        if not val:
            continue
        fid = str(f.get("id") or "").lower()
        label = str(f.get("label") or "").lower()
        ftype = str(f.get("type") or "").upper()
        if email is None and (fid == "username" or "email" in label or "user" in label or ftype == "EMAIL"):
            email = val
        elif password is None and (fid == "password" or "password" in label or ftype == "CONCEALED"):
            password = val

    if not email or not password:
        raise RuntimeError("Selected 1Password item is missing a username/email or password.")
    return email, password


def run_op(args: list[str]) -> Any:
    op_bin = shutil.which("op")
    if not op_bin:
        raise RuntimeError("1Password CLI (op) is not installed.")
    proc = subprocess.run([op_bin, *args], capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or f"op exited with {proc.returncode}").strip()
        raise RuntimeError(err)
    return json.loads(proc.stdout)


# ---------------------------------------------------------------------------
# CLI Entrypoint
# ---------------------------------------------------------------------------

def perform_sign_in(email: str, password: str) -> dict[str, Any]:
    email = email.strip()
    if not email or not password:
        raise RuntimeError("Enter your MyHarvia email and password.")
    endpoints = discover_endpoints()
    tokens = cognito_sign_in(
        email=email,
        password=password,
        user_pool_id=endpoints["users"]["userPoolId"],
        client_id=endpoints["users"]["clientId"],
    )
    save_creds({"email": email, "password": password, **tokens})
    return fetch_status()


def main(argv: list[str]) -> int:
    cmd = argv[1] if len(argv) > 1 else "status"
    try:
        if cmd == "status":
            print(json.dumps(fetch_status()))
            return 0

        if cmd == "signin":
            raw = sys.stdin.readline()
            payload = json.loads(raw) if raw.strip() else {}
            print(json.dumps(perform_sign_in(payload.get("email", ""), payload.get("password", ""))))
            return 0

        if cmd == "op-signin":
            item_id = argv[2] if len(argv) > 2 else ""
            vault_id = argv[3] if len(argv) > 3 else ""
            if not item_id:
                items = filter_harvia_op_items(run_op(["item", "list", "--categories", "Login", "--format", "json"]))
                if not items:
                    raise RuntimeError("No Harvia or Sauna login found in 1Password.")
                if len(items) > 1:
                    print(json.dumps({"ok": True, "needsChoice": True, "items": items}))
                    return 0
                item_id = items[0]["id"]
                vault_id = items[0]["vaultId"]

            get_args = ["item", "get", item_id, "--reveal", "--format", "json"]
            if vault_id:
                get_args.extend(["--vault", vault_id])
            email, password = parse_op_credentials(run_op(get_args))
            print(json.dumps(perform_sign_in(email, password)))
            return 0

        if cmd == "signout":
            if CREDS_FILE.exists():
                CREDS_FILE.unlink()
            print(json.dumps({
                "ok": True,
                "signedIn": False,
                "email": "",
                "devices": [],
                "onePasswordAvailable": shutil.which("op") is not None,
            }))
            return 0

        if cmd == "set":
            if len(argv) < 4:
                raise RuntimeError("Usage: saunabar-api.py set <device_id> <json_payload>")
            device_id = argv[2]
            state_payload = json.loads(argv[3])
            endpoints = discover_endpoints()
            graphql(
                endpoints,
                "device",
                "Mutation",
                "mutation Mutation($deviceId: ID!, $state: AWSJSON!, $getFullState: Boolean) {\n"
                "  requestStateChange(deviceId: $deviceId, state: $state, getFullState: $getFullState)\n"
                "}\n",
                {
                    "deviceId": device_id,
                    "state": json.dumps(state_payload),
                    "getFullState": False,
                },
            )
            print(json.dumps(fetch_status()))
            return 0

        if cmd == "restart":
            if len(argv) < 3:
                raise RuntimeError("Usage: saunabar-api.py restart <device_id>")
            device_id = argv[2]
            endpoints = discover_endpoints()
            status = fetch_status()
            dev = next((d for d in status.get("devices", []) if d["id"] == device_id), None)
            if dev and dev.get("startBlockReason"):
                raise RuntimeError(dev["startBlockReason"])

            mutation = (
                "mutation Mutation($deviceId: ID!, $state: AWSJSON!, $getFullState: Boolean) {\n"
                "  requestStateChange(deviceId: $deviceId, state: $state, getFullState: $getFullState)\n"
                "}\n"
            )
            if dev and dev.get("active"):
                graphql(
                    endpoints,
                    "device",
                    "Mutation",
                    mutation,
                    {"deviceId": device_id, "state": json.dumps({"active": 0}), "getFullState": False},
                )
                time.sleep(1.5)
            graphql(
                endpoints,
                "device",
                "Mutation",
                mutation,
                {"deviceId": device_id, "state": json.dumps({"active": 1}), "getFullState": False},
            )
            print(json.dumps(fetch_status()))
            return 0

        raise RuntimeError(f"Unknown command: {cmd}")
    except PermissionError as err:
        print(json.dumps({"ok": False, "authError": True, "error": str(err)}))
        return 0
    except Exception as err:
        print(json.dumps({"ok": False, "error": str(err)}))
        return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
