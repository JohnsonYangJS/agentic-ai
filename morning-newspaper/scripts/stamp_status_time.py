#!/usr/bin/env python3
"""以文件系统 mtime 校正 LLM 手写的时间戳（早报链路）。

为什么需要：`runtime/cron_status.json` 与 `runtime/cron_group_message.txt` 都由 07:55 的
LLM 任务直接写，`generated_at` 是模型"推算"的而不是读真实时钟。2026-11-05 实例：
`generated_at` 写成 `08:33:00`，而文件实际写入时间（mtime）是 `08:26:31`，群里回执也照抄 08:33。

guard / digest 判定"是否今天"时有 mtime 兜底，所以不影响投递；但下游看到的是错时间，
模型哪天写成明天，排障时会被误导。

做法：只信 mtime。`generated_at` 与 mtime 漂移超过 `--max-drift` 秒才改写（幂等），
同时把回执里形如「（2026-11-05 08:33 北京时间）」的时间替换成 mtime。
写盘后**恢复原 mtime**，否则改写本身会把 mtime 推到当前时刻，反而制造新的漂移。

默认 dry-run，`--apply` 才落盘；落盘用临时文件 + os.replace 保证原子性。
仅供本机早报链路调用，无第三方依赖（仅标准库）。
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import tempfile
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Asia/Shanghai")
MSG_TIME_RE = re.compile(r"（\d{4}-\d{2}-\d{2} \d{2}:\d{2} 北京时间）")


def atomic_write(path: Path, text: str, keep_mtime: bool = True) -> None:
    st = path.stat()
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".stamp-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    if keep_mtime:
        os.utime(path, (st.st_atime, st.st_mtime))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--runtime", default="/root/projects/agentic-ai/morning-newspaper/runtime")
    ap.add_argument("--max-drift", type=float, default=120.0, help="允许的秒级漂移，超过才改写")
    ap.add_argument("--apply", action="store_true", help="真正落盘；缺省只打印计划")
    a = ap.parse_args()

    rt = Path(a.runtime)
    status = rt / "cron_status.json"
    msg_file = rt / "cron_group_message.txt"
    if not status.is_file():
        print("[stamp] cron_status.json 不存在，跳过")
        return 0

    try:
        data = json.loads(status.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ValueError("not a JSON object")
    except Exception as exc:
        print(f"[stamp] cron_status.json 解析失败（{exc}），跳过")
        return 0

    mt = datetime.fromtimestamp(status.stat().st_mtime, TZ)
    want_iso = mt.replace(microsecond=0).isoformat()
    raw = str(data.get("generated_at") or "")

    drift = None
    try:
        p = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        if p.tzinfo is None:
            p = p.replace(tzinfo=TZ)
        drift = abs((p.astimezone(TZ) - mt).total_seconds())
    except Exception:
        pass

    if drift is not None and drift <= a.max_drift:
        print(f"[stamp] generated_at={raw} 与 mtime={want_iso} 一致（drift={drift:.0f}s），无需改写")
        return 0

    drift_txt = "解析失败" if drift is None else f"{drift:.0f}s"
    print(f"[stamp] generated_at={raw or '缺失'} 漂移={drift_txt} → 改写为 {want_iso}")
    data["generated_at"] = want_iso
    if a.apply:
        atomic_write(status, json.dumps(data, ensure_ascii=False, indent=2) + "\n")

    if msg_file.is_file():
        text = msg_file.read_text(encoding="utf-8")
        new_text, n = MSG_TIME_RE.subn(f"（{mt.strftime('%Y-%m-%d %H:%M')} 北京时间）", text)
        if n:
            print(f"[stamp] 回执内时间替换 {n} 处 → {mt.strftime('%Y-%m-%d %H:%M')}")
            if a.apply:
                atomic_write(msg_file, new_text)
        else:
            print("[stamp] 回执内未发现可替换的时间段")

    print("[stamp] 已落盘" if a.apply else "[stamp] dry-run，未落盘")
    return 0


if __name__ == "__main__":
    sys.exit(main())
