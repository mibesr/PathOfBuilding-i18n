# 自定义扩展词典目录 (`i18n/custom/`)

本目录存放随应用分发的内置补充词典，用于补齐上游在线语言包（`PobTools-DataV2-*.zip`）尚未收录或存在偏差的词条。

## 目录层级与加载优先级（后者覆盖前者）
1. `<USER_DIR>/pob-i18n/Data/<game>/<locale>/`（在线下载的基础词典包）
2. `i18n/custom/<locale>.json`（通用跨版本内置补充词典）
3. `i18n/custom/<game>/<locale>.json`（`poe1` / `poe2` 专属内置补充词典）
4. `<USER_DIR>/pob-i18n/custom/`（玩家个人本地覆写词典，语言包更新时永久保留）

## JSON 文件格式规范
`translator.lua` 仅读取顶层 `"entries"` 键值映射；顶层 `"_meta"` 字段用于记录词典来源、更新日期与条目统计，便于后续审计与去重：

```json
{
  "_meta": {
    "description": "PoE2 Simplified Chinese custom overrides",
    "sources": ["manual", "poe2db.tw"],
    "updated": "2026-12-14",
    "entry_count": 9
  },
  "entries": {
    "Beast Library": "野兽库"
  }
}
```

## 维护原则与常用命令
本目录遵循**“上游语言包为主、按需爬取补充、定期自动淘汰”**原则，仅保留上游尚未收录的关键词条与界面修复：

- **新赛季自动探测正式服版本并增量同步现役词条**：
  `python3 scripts/audit-custom-dict.py sync-live --game=poe2 --target=zh-rCN --apply`
- **针对指定核心实体文件按需并发抓取补充**：
  `python3 scripts/audit-custom-dict.py diff --game=poe2 --target=zh-rCN --ref=zh-rTW --files=items.json,gems.json,passives.json --fetch-db --apply`
- **上游语言包升级后自动淘汰已官方收录的冗余词条**：
  `python3 scripts/audit-custom-dict.py audit --game=poe2 --locale=zh-rCN --prune`
