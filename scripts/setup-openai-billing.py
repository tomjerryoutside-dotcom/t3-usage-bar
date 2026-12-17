#!/usr/bin/env python3
"""配置或停用 OpenAI API 赠额账单只读同步（基于 ego lite）。"""

import argparse
import hashlib
import json
import math
import os
import platform
import re
import sys
import tempfile
from pathlib import Path


PROJECT_RE = re.compile(r"^proj_[a-zA-Z0-9_-]+$")


def write_private_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(path.parent, 0o700)
    encoded = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
    fd, raw_tmp = tempfile.mkstemp(dir=path.parent, prefix=".openai-billing.")
    tmp = Path(raw_tmp)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp, path)
        os.chmod(path, 0o600)
    finally:
        tmp.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", metavar="proj_...", help="OpenAI Platform 中接收赠额的项目 ID（仅保存 SHA-256 摘要）")
    parser.add_argument("--amount", type=float, default=200.0, help="单笔赠额面值（美元，默认 200）")
    parser.add_argument("--status", action="store_true", help="查看当前本机配置与缓存状态")
    parser.add_argument("--disable", action="store_true", help="停用 OpenAI 账单同步并移除项目绑定")
    parser.add_argument("--clear-cache", action="store_true", help="配合 --disable 同时删除已缓存的账单读数")
    args = parser.parse_args()

    if platform.system() != "Darwin" or os.getuid() == 0:
        parser.exit(1, "请在 Mac 上使用当前登录的普通用户运行。\n")

    support_dir = Path.home() / "Library/Application Support/T3 Usage Bar"
    config_file = support_dir / "openai-billing.json"
    cache_file = support_dir / "api-grant.json"
    lock_file = support_dir / "openai-billing.lock"

    if args.disable:
        config_file.unlink(missing_ok=True)
        if args.clear_cache:
            cache_file.unlink(missing_ok=True)
            lock_file.unlink(missing_ok=True)
        print("已停用 OpenAI API 赠额账单同步。")
        return

    if args.status or not args.project:
        if not args.status and not args.project:
            parser.print_help()
            sys.exit(1)
        print(f"配置文件: {'已启用' if config_file.exists() else '未启用'} ({config_file})")
        if config_file.exists():
            data = json.loads(config_file.read_text(encoding="utf-8"))
            print(f"目标面值: ${data.get('amount')}")
            print(f"项目摘要: {str(data.get('projectDigest', ''))[:16]}…")
        if cache_file.exists():
            grant = json.loads(cache_file.read_text(encoding="utf-8"))
            print(f"上次读数: ${grant.get('balance'):.2f} (读取于 {grant.get('checkedAt')}, 到期 {grant.get('expiresAt')})")
        return

    project = args.project.strip()
    if not PROJECT_RE.fullmatch(project):
        parser.exit(1, "项目 ID 格式无效，应形如 proj_xxxxxxxx（可在 OpenAI Platform 项目设置链接中查看）。\n")
    if not math.isfinite(args.amount) or args.amount <= 0:
        parser.exit(1, "赠额面值必须是大于 0 的有效数字。\n")

    digest = hashlib.sha256(project.encode("utf-8")).hexdigest()
    amount = int(args.amount) if args.amount.is_integer() else round(args.amount, 2)
    write_private_json(config_file, {"projectDigest": digest, "amount": amount})
    print(f"已写入 {config_file}（面值 ${amount}，项目 ID 已转为 SHA-256 摘要保存）。")
    print("请确保已在 ego lite 登录 https://platform.openai.com 并切到对应组织，然后在面板点击「同步账单」。")


if __name__ == "__main__":
    main()
