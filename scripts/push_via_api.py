#!/usr/bin/env python3
"""用 GitHub Contents API 推送代码（绕开 git over HTTPS 的 TLS 问题）。

用法：
    export GITHUB_TOKEN=ghp_xxx
    python3 scripts/push_via_api.py --owner <用户名> --repo <仓库名>
"""
import argparse
import base64
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://api.github.com"
ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git", "dist", "build", "__pycache__", ".github_cache"}
SKIP_FILES = {".DS_Store"}


def log(msg):
    print("[*] %s" % msg, flush=True)


def api(method, path, token, payload=None, timeout=60):
    url = API + path
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    request.add_header("Authorization", "Bearer %s" % token)
    request.add_header("Accept", "application/vnd.github+json")
    request.add_header("X-GitHub-Api-Version", "2022-11-28")
    if data:
        request.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            content = response.read()
            return response.status, (json.loads(content.decode("utf-8")) if content else {})
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "ignore")
        try:
            return e.code, json.loads(body)
        except Exception:
            return e.code, {"message": body[:400]}


def collect():
    files = []
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        relative = path.relative_to(ROOT)
        if any(part in SKIP_DIRS for part in relative.parts):
            continue
        if path.name in SKIP_FILES or path.suffix == ".pyc":
            continue
        files.append((relative.as_posix(), path))
    return files


def push_file(token, owner, repo, branch, rel_path, path):
    data = path.read_bytes()
    content = base64.b64encode(data).decode("ascii")
    quoted = urllib.parse.quote(rel_path, safe="/")
    payload = {
        "message": "feat: 添加 %s" % rel_path,
        "content": content,
        "branch": branch,
    }
    status, body = api("PUT", "/repos/%s/%s/contents/%s" % (owner, repo, quoted), token, payload)
    if status in (200, 201):
        return True, None
    # 文件已存在时带上 sha 覆盖
    status2, meta = api("GET", "/repos/%s/%s/contents/%s" % (owner, repo, quoted), token)
    if status2 == 200 and isinstance(meta, dict) and meta.get("sha"):
        payload["sha"] = meta["sha"]
        status3, body3 = api("PUT", "/repos/%s/%s/contents/%s" % (owner, repo, quoted), token, payload)
        if status3 in (200, 201):
            return True, None
        return False, "HTTP %s %s" % (status3, body3.get("message", ""))
    return False, "HTTP %s %s" % (status, body.get("message", ""))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--owner", required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--branch", default="main")
    args = parser.parse_args()

    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if not token:
        print("[x] 请设置 GITHUB_TOKEN", file=sys.stderr)
        sys.exit(1)

    files = collect()
    log("准备上传 %d 个文件到 %s/%s" % (len(files), args.owner, args.repo))
    failed = []
    for index, (rel, path) in enumerate(files, 1):
        ok, err = push_file(token, args.owner, args.repo, args.branch, rel, path)
        if not ok:
            failed.append((rel, err))
            print("  ✗ %s -> %s" % (rel, err), flush=True)
        else:
            print("  ✓ %s (%d/%d)" % (rel, index, len(files)), flush=True)
    if failed:
        print("[x] %d 个文件失败" % len(failed), file=sys.stderr)
        sys.exit(2)
    log("全部上传完成")


if __name__ == "__main__":
    main()
