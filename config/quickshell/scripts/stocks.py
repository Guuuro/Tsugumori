#!/usr/bin/env python3
"""
Folio Markets & Watchlist Engine (concurrent Yahoo Finance + Fear & Greed + FX).
Commands:
  stocks.py cached
  stocks.py sync
  stocks.py add <query>
  stocks.py remove <symbol>
  stocks.py chart <symbol> <range: 1d|5d|1mo|6mo|1y>
"""

import concurrent.futures
import datetime as dt
import json
import os
import sys
import urllib.parse
import urllib.request
from pathlib import Path

CONFIG_HOME = Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config"))
CACHE_HOME = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))

FOLIO_DIR = CONFIG_HOME / "quickshell" / "folio"
WATCHLIST_FILE = FOLIO_DIR / "watchlist.txt"
LEGACY_WATCHLIST = CONFIG_HOME / "ambxst" / "stocks" / "watchlist.txt"
CACHE_FILE = CACHE_HOME / "folio" / "stocks.json"
LEGACY_FX_CACHE = CACHE_HOME / "magi-hud" / "currency.json"

UA = "Mozilla/5.0"
CNN_UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

DEFAULT_SYMBOLS = ["^GSPC", "^JKSE", "BBCA.JK", "GC=F", "GOOGL", "BTC-USD"]

ALIASES = {
    "GOLD": "GC=F",
    "SILVER": "SI=F",
    "OIL": "CL=F",
    "GOOGLE": "GOOGL",
    "SP500": "^GSPC",
    "S&P500": "^GSPC",
    "S&P 500": "^GSPC",
    "SPX": "^GSPC",
    "IHSG": "^JKSE",
    "IDX": "^JKSE",
    "DOW": "^DJI",
    "NASDAQ": "^IXIC",
    "NDX": "^NDX",
    "BTC": "BTC-USD",
    "ETH": "ETH-USD",
    "SOL": "SOL-USD",
    "BBCA": "BBCA.JK",
    "BBRI": "BBRI.JK",
    "BMRI": "BMRI.JK",
    "BBNI": "BBNI.JK",
    "TLKM": "TLKM.JK",
    "ASII": "ASII.JK",
    "GOTO": "GOTO.JK",
    "ANTM": "ANTM.JK",
    "BRIS": "BRIS.JK",
    "BREN": "BREN.JK",
    "ADRO": "ADRO.JK",
    "AMMN": "AMMN.JK",
    "ICBP": "ICBP.JK",
    "INDF": "INDF.JK",
    "UNVR": "UNVR.JK",
}

PRETTY = {
    "^GSPC": ("S&P 500", "S&P 500 Index"),
    "^JKSE": ("IHSG", "IDX Composite"),
    "^IXIC": ("NASDAQ", "Nasdaq Composite"),
    "^DJI": ("DOW", "Dow Jones Industrial"),
    "GC=F": ("GOLD", "Gold Futures"),
    "SI=F": ("SILVER", "Silver Futures"),
    "CL=F": ("WTI OIL", "Crude Oil Futures"),
    "BTC-USD": ("BTC", "Bitcoin USD"),
    "ETH-USD": ("ETH", "Ethereum USD"),
    "SOL-USD": ("SOL", "Solana USD"),
}


def ensure_watchlist() -> list[str]:
    if not WATCHLIST_FILE.exists():
        seed = ["^GSPC", "^JKSE"]
        if LEGACY_WATCHLIST.exists():
            try:
                for line in LEGACY_WATCHLIST.read_text(encoding="utf-8").splitlines():
                    s = line.strip()
                    if s and not s.startswith("#") and s not in seed:
                        seed.append(s)
            except Exception:
                pass
        for d in DEFAULT_SYMBOLS:
            if d not in seed:
                seed.append(d)
        WATCHLIST_FILE.parent.mkdir(parents=True, exist_ok=True)
        WATCHLIST_FILE.write_text("\n".join(seed) + "\n", encoding="utf-8")

    out = []
    for line in WATCHLIST_FILE.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if s and not s.startswith("#") and s not in out:
            out.append(s)
    return out or list(DEFAULT_SYMBOLS)


def save_watchlist(symbols: list[str]) -> None:
    WATCHLIST_FILE.parent.mkdir(parents=True, exist_ok=True)
    WATCHLIST_FILE.write_text("\n".join(symbols) + "\n", encoding="utf-8")


def http_json(url: str, headers: dict | None = None, timeout: float = 6.5):
    hdrs = {"User-Agent": UA}
    if headers:
        hdrs.update(headers)
    req = urllib.request.Request(url, headers=hdrs)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def resolve_query_symbol(raw_q: str) -> str:
    q = raw_q.strip().lstrip("+").strip()
    if not q:
        return ""
    up = q.upper()
    if up in ALIASES:
        return ALIASES[up]
    if "." in up or "-" in up or up.startswith("^") or "=" in up:
        return up
    try:
        enc = urllib.parse.quote(q)
        data = http_json(
            f"https://query1.finance.yahoo.com/v1/finance/search?q={enc}&quotesCount=5&newsCount=0",
            timeout=5.0,
        )
        quotes = data.get("quotes") or []
        for item in quotes:
            sym = item.get("symbol")
            if sym and item.get("quoteType") in ("EQUITY", "INDEX", "CRYPTOCURRENCY", "ETF", "FUTURE"):
                return sym
        if quotes and quotes[0].get("symbol"):
            return quotes[0]["symbol"]
    except Exception:
        pass
    return up


def fetch_quote(sym: str) -> dict | None:
    enc = urllib.parse.quote(sym, safe="")
    url = f"https://query1.finance.yahoo.com/v8/finance/chart/{enc}?range=1mo&interval=1d"
    try:
        data = http_json(url, timeout=6.5)
        res = (data.get("chart") or {}).get("result") or []
        if not res:
            return None
        r0 = res[0]
        meta = r0.get("meta") or {}
        ts_raw = r0.get("timestamp") or []
        q0 = ((r0.get("indicators") or {}).get("quote") or [{}])[0]
        closes_raw = q0.get("close") or []

        spark = []
        dates = []
        for t, c in zip(ts_raw, closes_raw):
            if c is not None:
                spark.append(round(float(c), 4))
                dates.append(dt.datetime.fromtimestamp(int(t)).strftime("%d %b"))

        price = float(meta.get("regularMarketPrice") or (spark[-1] if spark else 0.0))
        chart_prev = float(meta.get("chartPreviousClose") or (spark[0] if spark else price))
        # Yahoo's final 1d bar is the current session; overwrite its float32 close with exact price
        if len(spark) >= 2:
            spark[-1] = round(price, 4)
            prev_1d = spark[-2]
        else:
            prev_1d = float(meta.get("previousClose") or chart_prev or price)

        chg = price - prev_1d
        pct = (chg / prev_1d * 100.0) if prev_1d else 0.0
        month_pct = ((price - chart_prev) / chart_prev * 100.0) if chart_prev else 0.0

        currency = "PTS" if sym.startswith("^") else (meta.get("currency") or "USD")
        clean_sym = sym.replace(".JK", "").replace("^", "")
        name = meta.get("shortName") or meta.get("longName") or sym
        if sym in PRETTY:
            clean_sym, name = PRETTY[sym]

        return {
            "symbol": sym,
            "cleanSymbol": clean_sym,
            "name": name,
            "exchange": meta.get("exchangeName") or "",
            "currency": currency,
            "price": price,
            "previousClose": prev_1d,
            "change": chg,
            "percent": pct,
            "monthPercent": month_pct,
            "isPositive": chg >= 0,
            "dayHigh": float(meta.get("regularMarketDayHigh") or price),
            "dayLow": float(meta.get("regularMarketDayLow") or price),
            "fiftyTwoWeekHigh": float(meta.get("fiftyTwoWeekHigh") or price),
            "fiftyTwoWeekLow": float(meta.get("fiftyTwoWeekLow") or price),
            "volume": int(meta.get("regularMarketVolume") or 0),
            "spark": spark[-30:],
            "dates": dates[-30:],
        }
    except Exception:
        return None


def fetch_fear_greed() -> dict | None:
    try:
        data = http_json(
            "https://production.dataviz.cnn.io/index/fearandgreed/graphdata",
            headers={
                "User-Agent": CNN_UA,
                "Accept": "application/json, text/plain, */*",
                "Referer": "https://edition.cnn.com/",
                "Origin": "https://edition.cnn.com",
            },
            timeout=5.5,
        )
        fg = data.get("fear_and_greed") or {}
        if fg.get("score") is None:
            return None
        return {
            "score": round(float(fg["score"]), 1),
            "rating": str(fg.get("rating") or "").strip().title(),
            "previousClose": round(float(fg.get("previous_close") or fg["score"]), 1),
        }
    except Exception:
        return None


def fetch_fx() -> dict:
    try:
        data = http_json("https://open.er-api.com/v6/latest/USD", timeout=5.0)
        rates = data.get("rates") or {}
        if "IDR" in rates:
            return {
                "USD_IDR": round(float(rates["IDR"])),
                "USD_JPY": round(float(rates.get("JPY", 158.0)), 2),
                "USD_SGD": round(float(rates.get("SGD", 1.29)), 3),
                "USD_EUR": round(float(rates.get("EUR", 0.91)), 3),
            }
    except Exception:
        pass
    for p in (CACHE_FILE, LEGACY_FX_CACHE):
        if p.exists():
            try:
                old = json.loads(p.read_text(encoding="utf-8"))
                if "fx" in old and old["fx"]:
                    return old["fx"]
                r = old.get("rates") or {}
                if "IDR" in r:
                    return {
                        "USD_IDR": round(float(r["IDR"])),
                        "USD_JPY": round(float(r.get("JPY", 158.0)), 2),
                        "USD_SGD": round(float(r.get("SGD", 1.29)), 3),
                        "USD_EUR": round(float(r.get("EUR", 0.91)), 3),
                    }
            except Exception:
                pass
    return {"USD_IDR": 18227, "USD_JPY": 159.24, "USD_SGD": 1.29, "USD_EUR": 0.912}


def sync_all() -> dict:
    symbols = ensure_watchlist()
    old_cache = {}
    if CACHE_FILE.exists():
        try:
            old_cache = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
        except Exception:
            old_cache = {}

    quotes_by_sym = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        fut_quotes = {pool.submit(fetch_quote, s): s for s in symbols}
        fut_fg = pool.submit(fetch_fear_greed)
        fut_fx = pool.submit(fetch_fx)

        for fut, sym in fut_quotes.items():
            q = fut.result()
            if q:
                quotes_by_sym[sym] = q

        fg = fut_fg.result() or old_cache.get("fearGreed")
        fx = fut_fx.result()

    ordered = []
    old_items = {it.get("symbol"): it for it in (old_cache.get("items") or []) if isinstance(it, dict)}
    for s in symbols:
        if s in quotes_by_sym:
            ordered.append(quotes_by_sym[s])
        elif s in old_items:
            ordered.append(old_items[s])

    payload = {
        "updatedAt": dt.datetime.now().strftime("%H:%M"),
        "fearGreed": fg,
        "fx": fx,
        "items": ordered,
    }
    CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = CACHE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    tmp.replace(CACHE_FILE)
    return payload


def fetch_chart(sym: str, rng: str) -> dict:
    rng_map = {
        "1d": ("1d", "5m", "%H:%M"),
        "5d": ("5d", "30m", "%a %H:%M"),
        "1mo": ("1mo", "1d", "%d %b"),
        "6mo": ("6mo", "1d", "%d %b"),
        "1y": ("1y", "1wk", "%b '%y"),
    }
    r_param, iv_param, fmt = rng_map.get(rng.lower(), ("1mo", "1d", "%d %b"))
    enc = urllib.parse.quote(sym, safe="")
    url = f"https://query1.finance.yahoo.com/v8/finance/chart/{enc}?range={r_param}&interval={iv_param}"
    try:
        data = http_json(url, timeout=6.5)
        r0 = ((data.get("chart") or {}).get("result") or [None])[0]
        if not r0:
            return {"symbol": sym, "range": rng, "prices": [], "labels": []}
        meta = r0.get("meta") or {}
        ts_raw = r0.get("timestamp") or []
        closes = (((r0.get("indicators") or {}).get("quote") or [{}])[0]).get("close") or []
        prices = []
        labels = []
        for t, c in zip(ts_raw, closes):
            if c is not None:
                prices.append(round(float(c), 4))
                labels.append(dt.datetime.fromtimestamp(int(t)).strftime(fmt))
        ref = float(meta.get("chartPreviousClose") or (prices[0] if prices else 0.0))
        last = prices[-1] if prices else ref
        pct = ((last - ref) / ref * 100.0) if ref else 0.0
        return {
            "symbol": sym,
            "range": rng.lower(),
            "refPrice": ref,
            "prices": prices,
            "labels": labels,
            "percent": pct,
            "isPositive": last >= ref,
        }
    except Exception:
        return {"symbol": sym, "range": rng, "prices": [], "labels": []}


def main() -> int:
    cmd = sys.argv[1].lower() if len(sys.argv) >= 2 else "sync"
    if cmd == "cached":
        if CACHE_FILE.exists():
            try:
                data = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
                age = int(dt.datetime.now().timestamp() - CACHE_FILE.stat().st_mtime)
                data["ageSeconds"] = max(0, age)
                print(json.dumps(data, ensure_ascii=False))
                return 0
            except Exception:
                pass
        print("{}")
        return 0
    if cmd == "sync":
        print(json.dumps(sync_all(), ensure_ascii=False))
        return 0
    if cmd == "add" and len(sys.argv) >= 3:
        sym = resolve_query_symbol(" ".join(sys.argv[2:]))
        if sym:
            q = fetch_quote(sym)
            if q:
                syms = ensure_watchlist()
                if q["symbol"] not in syms:
                    syms.append(q["symbol"])
                    save_watchlist(syms)
        print(json.dumps(sync_all(), ensure_ascii=False))
        return 0
    if cmd == "remove" and len(sys.argv) >= 3:
        target = sys.argv[2].strip().upper()
        syms = [s for s in ensure_watchlist() if s.upper() != target]
        save_watchlist(syms)
        if CACHE_FILE.exists():
            try:
                c = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
                c["items"] = [it for it in (c.get("items") or []) if str(it.get("symbol", "")).upper() != target]
                CACHE_FILE.write_text(json.dumps(c, ensure_ascii=False), encoding="utf-8")
                print(json.dumps(c, ensure_ascii=False))
                return 0
            except Exception:
                pass
        print(json.dumps(sync_all(), ensure_ascii=False))
        return 0
    if cmd == "chart" and len(sys.argv) >= 4:
        print(json.dumps(fetch_chart(sys.argv[2], sys.argv[3]), ensure_ascii=False))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
