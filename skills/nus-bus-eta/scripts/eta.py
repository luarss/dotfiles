#!/usr/bin/env python3
import argparse, json, urllib.parse, urllib.request
from http.cookiejar import CookieJar

BASE = "https://inetapps.nus.edu.sg/univus/web/api"


def unwrap(v):
    while isinstance(v, str) and v.lstrip().startswith(("{", "[", '"')):
        v = json.loads(v)
    if isinstance(v, dict):
        return {k: unwrap(x) for k, x in v.items()}
    return v


def find(o, key):
    if isinstance(o, dict):
        if key in o:
            return o[key]
        o = list(o.values())
    if isinstance(o, list):
        for v in o:
            f = find(v, key)
            if f is not None:
                return f
    return None


def fetch(stops):
    jar = CookieJar()
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    op.open(BASE + "/login/loginPublic", timeout=15).read()
    headers = {"Content-Type": "application/json", "Accept": "application/json"}
    for c in jar:
        if "xsrf" in c.name.lower():
            headers["X-XSRF-TOKEN"] = urllib.parse.unquote(c.value)
    out = []
    for stop in stops:
        body = json.dumps({"methodpath": "/univus/api/bus-proxy/shuttle-service",
                           "busstopname": stop}).encode()
        with op.open(urllib.request.Request(BASE + "/esb", body, headers), timeout=15) as r:
            out.append(unwrap(json.load(r)))
    return out


def journeys(a, b, walk):
    start, end = find(a, "shuttles"), find(b, "shuttles")
    if start is None or end is None:
        raise ValueError("unexpected reply from NUS")
    rows = []
    for s in start:
        if s.get("busstopcode", "").endswith("-E"):
            continue
        for bus in s.get("_etas", []):
            if not bus.get("plate") or bus["eta"] < walk:
                continue
            later = [x["eta"] for t in end if t["name"] == s["name"]
                     for x in t.get("_etas", [])
                     if x.get("plate") == bus["plate"] and 0 < x["eta"] - bus["eta"] <= 45]
            if later:
                rows.append((min(later), bus["eta"], s["name"], bus["plate"]))
                break
    return sorted(rows)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("start")
    ap.add_argument("end")
    ap.add_argument("--walk", type=int, default=0)
    args = ap.parse_args()
    a, b = fetch([args.start.upper(), args.end.upper()])
    print("feed time:", find(a, "TimeStamp"))
    rows = journeys(a, b, args.walk)
    for arrive, board, name, plate in rows:
        print(f"{name} ({plate}): board in {board} min, arrive in {arrive} min")
    if not rows:
        print("no direct bus could be matched")
