#!/usr/bin/env python3
"""Fetch latest Gifted OTP code via IMAP (single or multi-account Auto mode) and paste via ADB."""

import argparse
import concurrent.futures
import email
import imaplib
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from email.header import decode_header
from email.utils import parsedate_to_datetime

CFG_PATH = os.path.expanduser("~/.scrcpy_otp.json")

CODE_IN_SUBJECT = re.compile(r"Gifted\s+Security\s+Code:\s*(\d{4,8})", re.I)
CODE_IN_BODY = re.compile(r"\b(\d{6})\b")


def load_config():
    if not os.path.exists(CFG_PATH):
        cfg = {
            "active": "auto",
            "sender_filter": "noreply@gifted.fyi",
            "subject_prefix": "Gifted Security Code:",
            "accounts": {},
        }
        save_config(cfg)
        return cfg
    with open(CFG_PATH, "r", encoding="utf-8") as f:
        cfg = json.load(f)
    if "accounts" not in cfg:
        acc = {
            "imap_host": cfg["imap_host"],
            "imap_port": cfg.get("imap_port", 993),
            "username": cfg["username"],
            "password": cfg["password"],
        }
        cfg = {
            "active": "kultprosvet",
            "sender_filter": "noreply@gifted.fyi",
            "subject_prefix": "Gifted Security Code:",
            "accounts": {"kultprosvet": acc},
        }
        save_config(cfg)
    return cfg


def save_config(cfg):
    with open(CFG_PATH, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)
    os.chmod(CFG_PATH, 0o600)


def decode_mime(val: str) -> str:
    if not val:
        return ""
    parts = decode_header(val)
    return "".join(
        p.decode(enc or "utf-8", errors="ignore") if isinstance(p, bytes) else p
        for p, enc in parts
    )


def extract_body_text(msg) -> str:
    body = ""
    if msg.is_multipart():
        for part in msg.walk():
            if part.get_content_type() in ("text/plain", "text/html"):
                payload = part.get_payload(decode=True)
                if payload:
                    body += "\n" + payload.decode(part.get_content_charset() or "utf-8", errors="ignore")
    else:
        payload = msg.get_payload(decode=True)
        if payload:
            body = payload.decode(msg.get_content_charset() or "utf-8", errors="ignore")
    body = re.sub(r"<(style|script)[^>]*>.*?</\1>", " ", body, flags=re.I | re.S)
    body = re.sub(r"<[^>]+>", " ", body)
    return re.sub(r"\s+", " ", body).strip()


def fetch_from_single_account(name: str, acc: dict, sender_filter: str, subject_prefix: str):
    M = imaplib.IMAP4_SSL(acc["imap_host"], int(acc.get("imap_port", 993)), timeout=10)
    try:
        M.login(acc["username"], acc["password"])
        typ, count_data = M.select("INBOX", readonly=True)
        if typ != "OK":
            return None
        total = int(count_data[0])
        if total == 0:
            return None
        start = max(1, total - 19)
        typ, msg_list = M.fetch(f"{start}:{total}", "(UID BODY.PEEK[HEADER.FIELDS (SUBJECT FROM DATE MESSAGE-ID)])")
        if typ != "OK":
            return None

        candidates = []
        for item in msg_list:
            if isinstance(item, tuple) and len(item) >= 2:
                seq_m = re.match(rb"^(\d+)\s+", item[0])
                uid_m = re.search(rb"UID\s+(\d+)", item[0])
                seq = seq_m.group(1).decode() if seq_m else None
                uid = uid_m.group(1).decode() if uid_m else seq
                candidates.append((seq, uid, item[1]))

        for seq, uid, raw_hdr in reversed(candidates):
            msg = email.message_from_bytes(raw_hdr)
            subj = decode_mime(msg.get("Subject", "")).strip()
            frm = decode_mime(msg.get("From", "")).lower()
            dt_str = msg.get("Date", "")
            msg_id = (msg.get("Message-ID", "") or "").strip()

            if sender_filter and sender_filter not in frm:
                continue
            if subject_prefix and not subj.lower().startswith(subject_prefix):
                continue

            code = None
            m = CODE_IN_SUBJECT.search(subj)
            if m:
                code = m.group(1)
            elif seq:
                typ_b, full_data = M.fetch(seq, "(BODY.PEEK[])")
                if typ_b == "OK" and full_data and isinstance(full_data[0], tuple):
                    full_msg = email.message_from_bytes(full_data[0][1])
                    text = extract_body_text(full_msg)
                    mb = CODE_IN_BODY.search(text)
                    if mb:
                        code = mb.group(1)

            if code:
                ts = 0.0
                age_sec = 999999
                try:
                    dt = parsedate_to_datetime(dt_str)
                    if dt.tzinfo is None:
                        dt = dt.replace(tzinfo=timezone.utc)
                    ts = dt.timestamp()
                    age_sec = max(0, int((datetime.now(timezone.utc) - dt).total_seconds()))
                except Exception:
                    pass
                return {
                    "code": code,
                    "age": age_sec,
                    "ts": ts,
                    "key": f"{name}:{uid}:{msg_id}",
                    "account": name,
                }
        return None
    finally:
        try:
            M.logout()
        except Exception:
            pass


def fetch_latest_otp(account_name: str = ""):
    cfg = load_config()
    accounts = cfg.get("accounts", {})
    if not accounts:
        raise RuntimeError("No mail accounts configured")

    sender_filter = (cfg.get("sender_filter") or "noreply@gifted.fyi").lower()
    subject_prefix = (cfg.get("subject_prefix") or "Gifted Security Code:").lower()
    target = account_name or cfg.get("active") or "auto"

    if target != "auto" and target in accounts:
        return fetch_from_single_account(target, accounts[target], sender_filter, subject_prefix)

    # Auto mode: query all configured accounts in parallel and pick the newest OTP
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(accounts))) as ex:
        futs = [
            ex.submit(fetch_from_single_account, n, a, sender_filter, subject_prefix)
            for n, a in accounts.items()
        ]
        for fut in concurrent.futures.as_completed(futs):
            try:
                res = fut.result()
                if res:
                    results.append(res)
            except Exception:
                pass
    if not results:
        return None
    results.sort(key=lambda r: r["ts"], reverse=True)
    return results[0]


def pick_adb_serial(preferred: str = "") -> str:
    if preferred:
        return preferred
    out = subprocess.check_output(["adb", "devices"], text=True)
    devices = []
    for line in out.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            devices.append(parts[0])
    if not devices:
        raise RuntimeError("No connected ADB device")
    for d in devices:
        if ":" in d:
            return d
    return devices[0]


def paste_to_device(code: str, preferred_serial: str = "") -> str:
    try:
        subprocess.run(["pbcopy"], input=code.encode("utf-8"), check=False)
    except Exception:
        pass
    serial = pick_adb_serial(preferred_serial)
    subprocess.check_call(["adb", "-s", serial, "shell", "input", "text", code])
    return serial


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--serial", default="")
    ap.add_argument("--account", default="")
    ap.add_argument("--set-active", default="")
    ap.add_argument("--list-accounts", action="store_true")
    ap.add_argument("--get-config", action="store_true")
    ap.add_argument("--save-config-json", default="")
    ap.add_argument("--test-imap-json", default="")
    ap.add_argument("--check-latest", action="store_true")
    ap.add_argument("--paste-code", default="")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    try:
        if args.get_config:
            print(json.dumps(load_config()))
            return

        if args.save_config_json:
            cfg = json.loads(args.save_config_json)
            save_config(cfg)
            print(json.dumps({"ok": True}))
            return

        if args.test_imap_json:
            acc = json.loads(args.test_imap_json)
            M = imaplib.IMAP4_SSL(acc["imap_host"], int(acc.get("imap_port", 993)), timeout=10)
            try:
                M.login(acc["username"], acc["password"])
                typ, cnt = M.select("INBOX", readonly=True)
                total = int(cnt[0]) if typ == "OK" else 0
                print(json.dumps({"ok": True, "messages": total}))
            finally:
                try:
                    M.logout()
                except Exception:
                    pass
            return

        if args.list_accounts:
            cfg = load_config()
            print(json.dumps({"active": cfg.get("active", "auto"), "accounts": list(cfg["accounts"].keys())}))
            return

        if args.set_active:
            cfg = load_config()
            if args.set_active != "auto" and args.set_active not in cfg["accounts"]:
                raise RuntimeError(f"Unknown account: {args.set_active}")
            cfg["active"] = args.set_active
            save_config(cfg)
            print(json.dumps({"ok": True, "active": args.set_active}))
            return

        if args.paste_code:
            serial = paste_to_device(args.paste_code, args.serial)
            print(json.dumps({"ok": True, "code": args.paste_code, "serial": serial}))
            return

        res = fetch_latest_otp(args.account)
        if not res:
            print(json.dumps({"ok": False, "error": "No OTP found"}))
            sys.exit(1)

        if args.check_latest or args.dry_run:
            print(json.dumps({"ok": True, **res}))
            return

        serial = paste_to_device(res["code"], args.serial)
        print(json.dumps({"ok": True, **res, "serial": serial}))
    except Exception as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        sys.exit(1)


if __name__ == "__main__":
    main()
