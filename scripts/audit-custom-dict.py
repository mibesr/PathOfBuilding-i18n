#!/usr/bin/env python3
"""
跨语言包完整度统计、PoE2DB/PoEDB 独立解析器并发抓取与自定义词典审计工具。

================================================================================
一、 设计架构与核心原则（独立解耦 + 公共能力复用）
================================================================================
1. 游戏版本策略隔离（GAME_STRATEGIES）：
   - poe1（对应 poedb.tw）与 poe2（对应 poe2db.tw）各自独立维护分类总表配置，互不污染。
   - 公共基础策略抽取为 COMMON_SKIP_STRATEGIES（跳过界面/动态词缀模板）与
     COMMON_WEB_STRATEGIES（通用实体抓取），消除重复配置。
2. 页面解析器职责单一（Parser Isolation）：
   - parse_standard_page : 通用解析器，提取物品/怪物/天赋纯标题并剥离末尾英文后缀；
   - parse_unique_page   : 暗金专用解析器，从 <div class="itemName"> 首行提取纯暗金主名，
                           并配对提取 <div class="flavourText"> 暗金背景故事；
   - parse_gem_page      : 技能宝石专用解析器，提取宝石名称与 <div class="secDescrText"> 技能描述。
3. 公共底层能力复用：
   - 线程局部 HTTPS 长连接池（_http_get）：支持 301/302 自动重定向与快速超时；
   - 分类总表批量配对（fetch_index_map）：一次请求配对 /us/<Page> 与 /<lang>/<Page> 链接；
   - 规则版本签名缓存（_scraper_schema_hash）：任何解析器/Slug 规则变更时自动保留正缓存、
     作废旧版空未命中记录；网络超时不写负缓存；支持 Ctrl+C 优雅中断保存。

================================================================================
二、 自定义词典存放规范（i18n/custom/）
================================================================================
- 存放位置：
  1. i18n/custom/<locale>.json        : PoE1 与 PoE2 共用的通用补充词典
  2. i18n/custom/<game>/<locale>.json : 单款游戏专属补充词典（如 i18n/custom/poe2/zh-rCN.json）
- 文件结构：
  所有类型（实体名称、长段技能/暗金背景描述、界面文本、# 数值模板）统一写入顶层 "entries"
  字典，加载时由 translator.lua 自动分发；顶层 "_meta" 记录来源、更新日期与总词条数。

================================================================================
三、 常用命令行示例
================================================================================
  # 1. 查看本地所有已下载语言包的逐文件及总词条数统计矩阵
  python3 scripts/audit-custom-dict.py stats --game=poe2

  # 2. 横向检索单个英文词条在本地各语言包、自定义词典及编年史三端的译文
  python3 scripts/audit-custom-dict.py query "Mighty Silverfist" --game=poe2 --fetch-db
  python3 scripts/audit-custom-dict.py query "The Shaper" --game=poe1 --fetch-db

  # 3. 对比缺失词条（按 GAME_STRATEGIES 自动跳过界面/模板文件），4 线程并发拉取并保存（内置请求间隔防限流）
  python3 scripts/audit-custom-dict.py diff --game=poe2 --target=zh-rCN --ref=zh-rTW --fetch-db --apply

  # 4. 仅抓取高价值核心实体文件（暗金、基底装备、技能宝石及描述、天赋节点）
  python3 scripts/audit-custom-dict.py diff --game=poe2 --target=zh-rCN --ref=zh-rTW --files=monsters.json,items.json,gems.json,passives.json --fetch-db --apply

  # 5. 仅针对指定文件小批量试抓验证（如暗金装备前 20 条）
  python3 scripts/audit-custom-dict.py diff --game=poe2 --target=zh-rCN --ref=zh-rTW --files=uniques.json --limit=20 --fetch-db

  # 6. 上游语言包升级后，自动检测并清理 i18n/custom/ 中已被官方收录的完全一致词条
  python3 scripts/audit-custom-dict.py audit --game=poe2 --locale=zh-rCN --prune
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import datetime
import hashlib
import html
import http.client
import json
import os
import pathlib
import platform
import re
import signal
import sys
import threading
import time
import urllib.parse

DB_HOST = {"poe1": "poedb.tw", "poe2": "poe2db.tw"}
POE2DB_LANG = {"zh-rCN": "cn", "zh-rTW": "tw", "ko-KR": "kr"}
USER_AGENT = "Mozilla/5.0 (compatible; PathOfBuilding-i18n/1.0)"
STOP_EVENT = threading.Event()
_TLS = threading.local()

# 剥离 HTML 标签并将 <br> 还原为换行符；中日韩文本自动清理内联标签导致的相邻汉字多余空格
def _clean_html(raw_html: str, is_cjk: bool = False) -> str:
    s = re.sub(r"<br\s*/?>", "\n", raw_html, flags=re.IGNORECASE)
    s = html.unescape(re.sub(r"<[^>]+>", "", s))
    text = "\n".join(l for l in (re.sub(r"[ \t]+", " ", x).strip() for x in s.splitlines()) if l)
    if is_cjk:
        cjk = r"\u4e00-\u9fff\uac00-\ud7af，。、：；！？（）「」『』"
        text = re.sub(rf"(?<=[{cjk}])\s+(?=[{cjk}])", "", text)
    return text

# 从网页 og:title / <title> / <h1> 提取本地化标题，过滤 404、首页及未翻译的英文原名/Slug
def _extract_raw_title(page_html: str, en_name: str) -> str | None:
    for pat in (r'<meta\s+property="og:title"\s+content="([^"]+)"', r'<title>([^<]+)</title>', r'<h1[^>]*>([^<]+)</h1>'):
        m = re.search(pat, page_html, re.IGNORECASE)
        if m:
            clean = re.split(r'\s*[-|–—]\s*(?:PoE2DB|PoEDB|流亡2编年史|流亡編年史|流放之路)', html.unescape(m.group(1)).strip(), maxsplit=1)[0].strip()
            norm = urllib.parse.unquote(clean).replace("_", " ").strip()
            if norm and norm.lower() != en_name.lower() and not clean.startswith("404") and clean not in ("Home", "家园", "家園", "홈"):
                return clean
    return None

# 按指定 CSS 类名提取网页正文中的多行文本块（如技能描述 secDescrText 或暗金背景 flavourText）
def _extract_div_blocks(page_html: str, cls_name: str, is_cjk: bool) -> list[str]:
    blocks = []
    for raw in re.findall(rf'class="[^"]*{cls_name}[^"]*"[^>]*>(.*?)</div>', page_html, re.IGNORECASE | re.DOTALL):
        c = _clean_html(raw, is_cjk)
        if c and c not in blocks:
            blocks.append(c)
    return blocks

def parse_standard_page(page_html: str, en_name: str, is_cjk: bool) -> tuple[str | None, list[str]]:
    """通用解析器：提取物品、怪物与天赋标题，剥离末尾残留英文后缀。"""
    title = _extract_raw_title(page_html, en_name)
    if title and is_cjk and re.search(r"[\u4e00-\u9fff\uac00-\ud7af]", title):
        title = re.sub(r"\s+[A-Za-z][A-Za-z0-9' -]*$", "", title).strip()
    return title, []

def parse_unique_page(page_html: str, en_name: str, is_cjk: bool) -> tuple[str | None, list[str]]:
    """暗金专用解析器：从 itemName 首行提取纯暗金主名，并提取 flavourText 背景故事。"""
    title = _extract_raw_title(page_html, en_name)
    if title and is_cjk:
        m_item = re.search(r'class="[^"]*itemName[^"]*"[^>]*>(.*?)</div>', page_html, re.IGNORECASE | re.DOTALL)
        if m_item:
            first_line = _clean_html(m_item.group(1), is_cjk=True).splitlines()[0].strip()
            if first_line and first_line.lower() != en_name.lower():
                title = first_line
        elif " " in title:
            title = title.rsplit(" ", 1)[0].strip()
    return title, _extract_div_blocks(page_html, "flavourText", is_cjk)

def parse_gem_page(page_html: str, en_name: str, is_cjk: bool) -> tuple[str | None, list[str]]:
    """技能宝石专用解析器：提取宝石名称与 secDescrText 技能机制描述。"""
    title, _ = parse_standard_page(page_html, en_name, is_cjk)
    return title, _extract_div_blocks(page_html, "secDescrText", is_cjk)

COMMON_SKIP_STRATEGIES: dict[str, dict] = {
    "ui.json":           {"mode": "skip", "reason": "PoB 软件原生界面文本"},
    "pob_manual.json":   {"mode": "skip", "reason": "PoB 人工补充界面提示"},
    "stats.json":        {"mode": "skip", "reason": "含 # 占位符的动态词缀模板"},
    "ggpk_display.json": {"mode": "skip", "reason": "由暗金/宝石正文提取或上游包同步"},
    "tags.json":         {"mode": "skip", "reason": "底层标签关键词"},
    "title_words.json":  {"mode": "skip", "reason": "魔法/稀有随机前后缀标题词"},
}

COMMON_WEB_STRATEGIES: dict[str, dict] = {
    "monsters.json": {"mode": "web", "slug_style": "monster", "parser": parse_standard_page, "index_pages": ()},
    "uniques.json":  {"mode": "skip", "reason": "现役暗金已完整收录，剩余差集为稀有怪随机词缀碎片"},
    "passives.json": {"mode": "web", "slug_style": "exact",   "parser": parse_standard_page, "index_pages": ("Keystone", "Notable"), "max_key_len": 48},
}

GAME_STRATEGIES: dict[str, dict[str, dict]] = {
    "poe2": {
        **COMMON_SKIP_STRATEGIES,
        **COMMON_WEB_STRATEGIES,
        "items.json": {"mode": "web", "slug_style": "exact", "parser": parse_standard_page, "index_pages": ("Currency", "Waystones", "Jewels", "Weapons", "Armour", "Jewellery", "Flasks", "Charms", "Relics")},
        "gems.json":  {"mode": "web", "slug_style": "gem",   "parser": parse_gem_page,      "index_pages": ("Skill_Gems", "Support_Gems", "Spirit_Gems", "Lineage_Supports"), "max_key_len": 48},
    },
    "poe1": {
        **COMMON_SKIP_STRATEGIES,
        **COMMON_WEB_STRATEGIES,
        "items.json": {"mode": "web", "slug_style": "exact", "parser": parse_standard_page, "index_pages": ("Currency", "Maps", "Jewels")},
        "gems.json":  {"mode": "web", "slug_style": "gem",   "parser": parse_gem_page,      "index_pages": ("Skill_Gems", "Support_Gems", "Transfigured_Gems"), "max_key_len": 48},
    },
}
DEFAULT_STRATEGY = {"mode": "web", "slug_style": "exact", "parser": parse_standard_page, "index_pages": ()}

def _on_sigint(signum, frame):
    if STOP_EVENT.is_set():
        print("\n[Force Exit] 收到二次中断信号，立即退出。", flush=True)
        os._exit(130)
    STOP_EVENT.set()
    print("\n[Interrupt] 收到 Ctrl+C，正在收尾当前并发批次并保存数据...", flush=True)

signal.signal(signal.SIGINT, _on_sigint)

def read_json(path: pathlib.Path, default=None):
    if not path.is_file():
        return {} if default is None else default
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except Exception:
        return {} if default is None else default

def write_json(path: pathlib.Path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

def save_custom_dict(path: pathlib.Path, doc: dict, add_source: str | None = None):
    entries = dict(sorted((doc.get("entries") or {}).items()))
    meta = doc.get("_meta") if isinstance(doc.get("_meta"), dict) else {}
    sources = list(meta.get("sources") or ["manual"])
    if add_source and add_source not in sources:
        sources.append(add_source)
    meta["description"] = meta.get("description") or f"Custom dictionary overrides ({path.parent.name}/{path.stem})"
    meta["sources"] = sources
    meta["updated"] = datetime.date.today().isoformat()
    meta["entry_count"] = len(entries)
    write_json(path, {"_meta": meta, "entries": entries})

def default_user_dir(game: str) -> pathlib.Path:
    sys_name = platform.system()
    app = "PathOfBuilding-i18n-PoE2" if (sys_name == "Darwin" and game == "poe2") else (
          "PathOfBuilding-i18n" if sys_name == "Darwin" else (
          "Path of Building - PoE2" if game == "poe2" else "Path of Building"))
    if sys_name == "Darwin":
        return pathlib.Path.home() / "Library/Application Support" / app
    if sys_name == "Windows":
        return pathlib.Path(os.environ.get("APPDATA", "")) / app
    return pathlib.Path(os.environ.get("XDG_DATA_HOME", pathlib.Path.home() / ".local/share")) / app

def load_locale_files(locale_dir: pathlib.Path) -> dict[str, dict[str, str]]:
    out = {}
    if not locale_dir.is_dir():
        return out
    for jf in sorted(locale_dir.glob("*.json")):
        if jf.name in ("meta.json", "ggpk_groups.json") or jf.name.endswith("_by_id.json"):
            continue
        entries = read_json(jf).get("entries")
        if isinstance(entries, dict):
            parsed = {
                k: v if isinstance(v, str) else ((v.get("translation") or v.get("zh") or v.get("tw") or v.get("text") or "") if isinstance(v, dict) else "")
                for k, v in entries.items() if isinstance(k, str)
            }
            out[jf.name] = {k: v for k, v in parsed.items() if v}
    return out

def is_internal_dnt(en_key: str, ref_val: str = "") -> bool:
    if any(tag in en_key for tag in ("[DNT", "(DNT)", "[ANY MONSTER]", "{0}", "{1}", "#")) or ref_val in ("WIP", "N/A") or en_key == "N/A":
        return True
    # 过滤句子片段、括号注释项及 PoE1 遗留契约
    if en_key.endswith((".", ",")) or en_key.startswith(("[", "(")) or en_key.startswith(("Contract:", "Blueprint:", "Advanced ", "Expert ")):
        return True
    return False

def _http_get(host: str, path: str, timeout: float = 3.5) -> tuple[str | None, int]:
    """返回 (响应文本或None, HTTP状态码; 网络异常/超时返回 0)。"""
    for _ in range(3):
        if STOP_EVENT.is_set():
            return None, 0
        try:
            conn = getattr(_TLS, "conn", None)
            if conn is None or getattr(_TLS, "host", None) != host:
                if conn:
                    conn.close()
                conn = http.client.HTTPSConnection(host, timeout=timeout)
                _TLS.conn, _TLS.host = conn, host
            conn.request("GET", path, headers={"User-Agent": USER_AGENT, "Connection": "keep-alive"})
            resp = conn.getresponse()
            body = resp.read().decode("utf-8", errors="ignore")
            if resp.status in (301, 302, 307, 308):
                loc = resp.getheader("Location") or ""
                path = loc.split(host, 1)[-1] if host in loc else loc
                if path.startswith("/"):
                    continue
            if not STOP_EVENT.is_set():
                time.sleep(0.05)
            return (body if resp.status == 200 else None), resp.status
        except Exception:
            if getattr(_TLS, "conn", None):
                try:
                    _TLS.conn.close()
                except Exception:
                    pass
                _TLS.conn = None
    return None, 0

# 根据词条类型构造候选 URL Slug（monster 模式额外支持按逗号/称号截断提取首领主名）
def build_slugs(en_name: str, slug_style: str) -> list[str]:
    no_apos = en_name.replace("'", "")
    cap_name = no_apos[:1].upper() + no_apos[1:].lower() if no_apos else ""
    candidates = [
        en_name.replace(" ", "_"),
        no_apos.replace(" ", "_"),
        re.sub(r"[,']", "", en_name).replace(" ", "_"),
        no_apos.replace("-", "_").replace(" ", "_"),
        no_apos.replace("-", "").replace(" ", "_"),
        cap_name.replace(" ", "_"),
    ]
    if slug_style == "monster":
        base = re.split(r",|\s+of\s+the\s+|\s+the\s+", en_name, maxsplit=1)[0].strip()
        if base and base != en_name:
            candidates.append(base.replace("'", "").replace(" ", "_"))
    elif slug_style == "gem" and not en_name.endswith("Support"):
        candidates.append(f"{no_apos.replace(' ', '_')}_Support")
    return list(dict.fromkeys(s for s in candidates if s))

def _parse_slug_links(page_html: str, lang_prefix: str) -> dict[str, str]:
    """兼容提取总表正文中的相对路径（href="The_Adorned"）与带前缀路径（href="/cn/..."）。"""
    out: dict[str, str] = {}
    pat = rf'<a\b[^>]*href=["\'](?:(?:/{re.escape(lang_prefix)}/)?)([^"\'#?/:]+)["\'][^>]*>(.*?)</a>'
    for slug, inner in re.findall(pat, page_html, re.IGNORECASE | re.DOTALL):
        text = _clean_html(inner, is_cjk=(lang_prefix in ("cn", "tw", "kr")))
        if text and len(text) <= 80 and slug not in out:
            out[slug] = text
    return out

# 配对请求 /us/<Page> 与 /<lang>/<Page> 分类总表页，通过相同的 Slug 锚点一次性批量提取中英文对照表
def fetch_index_map(pages: tuple[str, ...], lang_prefix: str, host: str, verbose: bool = False) -> dict[str, str]:
    mapping: dict[str, str] = {}
    for page in pages:
        if STOP_EVENT.is_set():
            break
        loc_html, loc_st = _http_get(host, f"/{lang_prefix}/{page}", timeout=6.0)
        us_html, us_st = _http_get(host, f"/us/{page}", timeout=6.0)
        loc_links = _parse_slug_links(loc_html or "", lang_prefix)
        us_links = _parse_slug_links(us_html or "", "us")
        before = len(mapping)
        for slug, en_text in us_links.items():
            tr_text = loc_links.get(slug)
            if tr_text and tr_text.lower() != en_text.lower():
                mapping.setdefault(en_text, tr_text)
        added = len(mapping) - before
        sample = list(mapping.items())[:3]
        if verbose:
            print(f"  [IndexDebug] {page}: {lang_prefix}_status={loc_st}(links={len(loc_links)}), us_status={us_st}(links={len(us_links)}), paired=+{added}, sample={sample}", flush=True)
    return mapping

# 抓取单个词条详情页并调用策略指定的专用解析器；若包含正文描述块则同步抓取 /us/ 页配对长文本
def fetch_one(en_name: str, lang_prefix: str, host: str, strategy: dict, verbose: bool = False) -> tuple[str, str | None, dict[str, str], bool]:
    slugs = build_slugs(en_name, strategy.get("slug_style", "exact"))
    parser = strategy.get("parser") or parse_standard_page
    is_cjk = lang_prefix in ("cn", "tw", "kr")
    had_net_error = False
    for slug in slugs:
        if STOP_EVENT.is_set():
            return en_name, None, {}, False
        q = urllib.parse.quote(slug, safe="_-")
        if verbose:
            print(f"    [HTTP] GET https://{host}/{lang_prefix}/{q}", flush=True)
        body, status = _http_get(host, f"/{lang_prefix}/{q}")
        if status == 0:
            had_net_error = True
            continue
        if body:
            tr, loc_b = parser(body, en_name, is_cjk)
            if tr:
                extra = {}
                if loc_b:
                    us_body, _ = _http_get(host, f"/us/{q}")
                    _, en_b = parser(us_body, en_name, False) if us_body else (None, [])
                    if len(en_b) == len(loc_b):
                        extra = {eb: lb for eb, lb in zip(en_b, loc_b) if eb != lb}
                return en_name, tr, extra, False
    return en_name, None, {}, (not had_net_error and not STOP_EVENT.is_set())

# 计算所有 Slug 构造与页面解析函数的字节码签名，规则变更时自动触发旧版空未命中缓存失效
def _scraper_schema_hash() -> str:
    funcs = (_clean_html, _extract_raw_title, _parse_slug_links, build_slugs, parse_standard_page, parse_unique_page, parse_gem_page)
    sig = ":".join(str(fn.__code__.co_consts) for fn in funcs)
    return hashlib.sha1(sig.encode("utf-8")).hexdigest()[:12]

def load_web_cache(path: pathlib.Path) -> dict[str, str]:
    raw = read_json(path)
    cur_schema = _scraper_schema_hash()
    if raw.get("_schema") != cur_schema:
        return {k: v for k, v in raw.items() if k != "_schema" and isinstance(v, str) and v}
    return {k: v for k, v in raw.items() if k != "_schema" and isinstance(v, str)}

def save_web_cache(path: pathlib.Path, cache: dict[str, str]):
    out = {"_schema": _scraper_schema_hash()}
    out.update(dict(sorted(cache.items())))
    write_json(path, out)

# 子命令 stats：输出本地已下载各语言包的逐文件词条数统计矩阵
def cmd_stats(args):
    base = default_user_dir(args.game) / "pob-i18n/Data" / args.game
    if not base.is_dir():
        sys.exit(f"[Error] Local dictionary directory not found: {base}")
    locales = sorted(d.name for d in base.iterdir() if d.is_dir())
    files = sorted({f.name for d in base.iterdir() if d.is_dir() for f in d.glob("*.json") if f.name != "meta.json"})
    print(f"=== Dictionary Completeness Matrix ({args.game}) ===")
    print(f"{'File':<26} | " + " | ".join(f"{l:>10}" for l in locales))
    print("-" * (28 + 13 * len(locales)))
    totals = {l: 0 for l in locales}
    for fn in files:
        row = []
        for l in locales:
            doc = read_json(base / l / fn)
            cnt = len(doc.get("entries") or doc.get("groups") or {})
            totals[l] += cnt
            row.append(f"{cnt:>10}")
        print(f"{fn:<26} | " + " | ".join(row))
    print("-" * (28 + 13 * len(locales)))
    print(f"{'TOTAL ENTRIES':<26} | " + " | ".join(f"{totals[l]:>10}" for l in locales))
    if totals:
        best = max(totals.items(), key=lambda kv: kv[1])
        print(f"\n[Summary] Most complete pack: {best[0]} ({best[1]} entries)")

# 子命令 query：横向检索单个英文词条在本地词典、内置自定义词典及在线编年史中的译文
def cmd_query(args):
    base = default_user_dir(args.game) / "pob-i18n/Data" / args.game
    locs = [args.locale] if args.locale else list(POE2DB_LANG.keys())
    print(f"=== Cross-Locale Query: {repr(args.key)} ({args.game}) ===")
    for l in locs:
        hits = [(fn, m[args.key]) for fn, m in load_locale_files(base / l).items() if args.key in m]
        print(f"  [local:{l:<6}] -> {hits[0][1]!r} ({hits[0][0]})" if hits else f"  [local:{l:<6}] -> MISSING")
        for cf in (pathlib.Path(f"i18n/custom/{l}.json"), pathlib.Path(f"i18n/custom/{args.game}/{l}.fetched.json"), pathlib.Path(f"i18n/custom/{args.game}/{l}.json")):
            val = (read_json(cf).get("entries") or {}).get(args.key)
            if val:
                print(f"  [custom:{cf}] -> {val!r}")
    host = DB_HOST.get(args.game)
    if args.fetch_db and host:
        for l in locs:
            if l not in POE2DB_LANG or STOP_EVENT.is_set():
                continue
            prefix = POE2DB_LANG[l]
            cp = pathlib.Path(f".cache/{args.game}_{prefix}.json")
            cache = load_web_cache(cp)
            if cache.get(args.key):
                tr, origin = cache[args.key], "cache"
            else:
                _, tr, _, definite_miss = fetch_one(args.key, prefix, host, DEFAULT_STRATEGY, args.verbose)
                origin = "web"
                if tr:
                    cache[args.key] = tr
                    save_web_cache(cp, cache)
                elif definite_miss:
                    cache[args.key] = ""
                    save_web_cache(cp, cache)
            print(f"  [{host}/{prefix:<2}] ({origin}) -> {tr!r}" if tr else f"  [{host}/{prefix:<2}] ({origin}) -> NOT FOUND")

# 子命令 diff：按 GAME_STRATEGIES 对比目标语言缺失项，执行总表预匹配 + 并发详情抓取并写入自定义词典
def cmd_diff(args):
    base = default_user_dir(args.game) / "pob-i18n/Data" / args.game
    ref_files, tgt_files = load_locale_files(base / args.ref), load_locale_files(base / args.target)
    if not ref_files:
        sys.exit(f"[Error] Reference locale '{args.ref}' not found under {base}")
    manual_path = pathlib.Path(f"i18n/custom/{args.game}/{args.target}.json")
    custom_path = pathlib.Path(f"i18n/custom/{args.game}/{args.target}.fetched.json")
    existing = {**(read_json(manual_path).get("entries") or {}), **(read_json(custom_path).get("entries") or {})}
    host = DB_HOST.get(args.game)
    prefix = POE2DB_LANG.get(args.target, "")
    cp = pathlib.Path(f".cache/{args.game}_{prefix}.json")
    cache = load_web_cache(cp) if args.fetch_db else {}
    names = [f.strip() for f in args.files.split(",") if f.strip()] if args.files else sorted(ref_files)
    supplement, unresolved = {}, []

    print(f"=== Missing Entries Diff: target={args.target} vs ref={args.ref} ({args.game}) ===")
    try:
        for fn in names:
            if STOP_EVENT.is_set():
                break
            r_map, t_map = ref_files.get(fn, {}), tgt_files.get(fn, {})
            strat = GAME_STRATEGIES.get(args.game, {}).get(fn, DEFAULT_STRATEGY)
            if strat.get("mode") == "skip" and not args.files:
                print(f"  {fn:<26}: ref={len(r_map):>5} | target={len(t_map):>5} | [SKIP: {strat.get('reason', 'configured skip')}]")
                continue

            max_len = strat.get("max_key_len") or 0
            missing = [
                k for k, v in r_map.items()
                if k not in t_map and k not in existing and not is_internal_dnt(k, v)
                and (max_len == 0 or len(k) <= max_len)
            ]
            if args.limit > 0:
                missing = missing[:args.limit]

            to_fetch, fetched_cnt, idx_hits = [], 0, 0
            index_pages = tuple(strat.get("index_pages") or ())
            if args.fetch_db and host and prefix and index_pages and any(k not in cache for k in missing):
                idx_map = fetch_index_map(index_pages, prefix, host, args.verbose)
                if idx_map:
                    for k in missing:
                        if k not in cache and k in idx_map:
                            cache[k] = idx_map[k]
                            idx_hits += 1
                    if idx_hits > 0:
                        save_web_cache(cp, cache)
                        print(f"  [Index] {fn}: bulk-matched {idx_hits} entries from {index_pages}", flush=True)

            for k in missing:
                if args.fetch_db and host and prefix and strat.get("mode") == "web":
                    if k in cache and (cache[k] or not args.retry_miss):
                        if cache[k]:
                            supplement[k] = cache[k]
                            fetched_cnt += 1
                        else:
                            unresolved.append((fn, k, r_map[k]))
                    else:
                        to_fetch.append(k)
                else:
                    unresolved.append((fn, k, r_map[k]))

            if args.index_only:
                unresolved.extend((fn, k, r_map[k]) for k in to_fetch)
            elif to_fetch and not STOP_EVENT.is_set():
                print(f"  [Fetch] {fn} (style={strat.get('slug_style')}, parser={strat.get('parser', parse_standard_page).__name__}, workers={args.workers}, cached_hits={fetched_cnt}): {len(to_fetch)} queries ...", flush=True)
                with ThreadPoolExecutor(max_workers=args.workers) as pool:
                    futs = {pool.submit(fetch_one, k, prefix, host, strat, args.verbose): k for k in to_fetch}
                    for i, fut in enumerate(as_completed(futs), 1):
                        if STOP_EVENT.is_set():
                            break
                        k, tr, extra, definite_miss = fut.result()
                        if tr:
                            cache[k] = tr
                            supplement[k] = tr
                            supplement.update(extra)
                            fetched_cnt += 1
                            tag = f" (+{len(extra)} body)" if extra else ""
                            print(f"    [{i}/{len(to_fetch)}] (web    ) {k} -> {tr}{tag}", flush=True)
                        else:
                            if definite_miss:
                                cache[k] = ""
                            unresolved.append((fn, k, r_map[k]))
                            status_tag = "miss" if definite_miss else "net-err"
                            print(f"    [{i}/{len(to_fetch)}] ({status_tag:<7}) {k} (ref: {r_map[k]})", flush=True)
                        if i % 40 == 0:
                            save_web_cache(cp, cache)
                            print(f"    [Cache] 已自动保存阶段进度 ({i}/{len(to_fetch)}) -> {cp}", flush=True)
            print(f"  {fn:<26}: ref={len(r_map):>5} | target={len(t_map):>5} | missing={len(missing):>5} | matched={fetched_cnt:>5}")
    finally:
        if args.fetch_db and prefix:
            save_web_cache(cp, cache)

    print(f"\n[Summary] Total matched ({args.target}): {len(supplement)} | Unresolved: {len(unresolved)}")
    if args.export_unresolved and unresolved:
        out_p = pathlib.Path(args.export_unresolved)
        write_json(out_p, {k: {"ref": rv, "translation": ""} for _, k, rv in unresolved})
        print(f"[OK] Exported {len(unresolved)} unresolved entries to {out_p}")
    if args.apply and supplement:
        doc = read_json(custom_path, {"entries": {}})
        doc.setdefault("entries", {}).update(supplement)
        save_custom_dict(custom_path, doc, add_source=host if args.fetch_db and host else "manual")
        print(f"[OK] Saved {len(supplement)} entries into {custom_path} (total={len(doc['entries'])})")
    elif supplement and not args.apply:
        print(f"[Hint] Re-run with --apply to save these {len(supplement)} entries into {custom_path}")

# 子命令 audit：对比 i18n/custom/ 与官方基础包，支持 --prune 自动清理已完全一致的冗余词条
def cmd_audit(args):
    base = default_user_dir(args.game) / "pob-i18n/Data" / args.game / args.locale
    official = {k: v for m in load_locale_files(base).values() for k, v in m.items()}
    print(f"[Info] Loaded {len(official)} official entries from {base}")
    for cf in (pathlib.Path(f"i18n/custom/{args.locale}.json"), pathlib.Path(f"i18n/custom/{args.game}/{args.locale}.fetched.json"), pathlib.Path(f"i18n/custom/{args.game}/{args.locale}.json")):
        if not cf.is_file():
            continue
        doc = read_json(cf)
        entries = doc.get("entries") or {}
        same = [k for k, v in entries.items() if official.get(k) == v]
        diff = [(k, v, official[k]) for k, v in entries.items() if k in official and official[k] != v]
        print(f"\n=== Audit {cf} (total={len(entries)}, identical={len(same)}, conflicts={len(diff)}) ===")
        for k, cv, ov in diff:
            print(f"  ! {k}\n      custom  : {cv}\n      official: {ov}")
        if args.prune and same:
            for k in same:
                del entries[k]
            save_custom_dict(cf, doc)
            print(f"  [OK] Pruned {len(same)} identical entries from {cf} (remaining={len(entries)})")

def main():
    ap = argparse.ArgumentParser(description="Strategy-driven cross-locale dictionary analyzer, concurrent DB fetcher & custom dict auditor.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p1 = sub.add_parser("stats", help="Show per-file & total entry counts across all downloaded locales")
    p1.add_argument("--game", default="poe2", choices=["poe1", "poe2"])
    p1.set_defaults(func=cmd_stats)

    p2 = sub.add_parser("query", help="Look up an English string across local packs, custom dicts, and poedb/poe2db")
    p2.add_argument("key")
    p2.add_argument("--game", default="poe2", choices=["poe1", "poe2"])
    p2.add_argument("--locale", default="", choices=["", *POE2DB_LANG.keys()])
    p2.add_argument("--fetch-db", "--fetch-poe2db", dest="fetch_db", action="store_true")
    p2.add_argument("--verbose", action="store_true")
    p2.set_defaults(func=cmd_query)

    p3 = sub.add_parser("diff", help="Find missing entries vs reference locale using GAME_STRATEGIES")
    p3.add_argument("--game", default="poe2", choices=["poe1", "poe2"])
    p3.add_argument("--ref", default="zh-rTW")
    p3.add_argument("--target", default="zh-rCN", choices=list(POE2DB_LANG.keys()))
    p3.add_argument("--files", default="", help="Comma-separated filenames (empty = run all web-enabled files in GAME_STRATEGIES)")
    p3.add_argument("--limit", type=int, default=0, help="Max missing keys per file to process (0 = all)")
    p3.add_argument("--workers", type=int, default=4, help="Concurrent HTTP workers (default: 4)")
    p3.add_argument("--retry-miss", action="store_true", help="Retry previously cached misses")
    p3.add_argument("--fetch-db", "--fetch-poe2db", dest="fetch_db", action="store_true")
    p3.add_argument("--index-only", action="store_true", help="Only bulk-match via category index tables (skip per-item web requests)")
    p3.add_argument("--apply", action="store_true")
    p3.add_argument("--export-unresolved", default="")
    p3.add_argument("--verbose", action="store_true")
    p3.set_defaults(func=cmd_diff)

    p4 = sub.add_parser("audit", help="Audit i18n/custom/ against official Data/ packs")
    p4.add_argument("--game", default="poe2", choices=["poe1", "poe2"])
    p4.add_argument("--locale", default="zh-rCN", choices=list(POE2DB_LANG.keys()))
    p4.add_argument("--prune", action="store_true")
    p4.set_defaults(func=cmd_audit)

    args = ap.parse_args()
    args.func(args)

if __name__ == "__main__":
    main()
