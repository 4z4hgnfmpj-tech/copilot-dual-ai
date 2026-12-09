#!/usr/bin/env python3
"""一条命令走完：GitHub 建仓库 → 推送代码 → 触发 Actions → 等编译 → 下载未签名 IPA。

用法：
    export GITHUB_TOKEN=ghp_xxx      # 或 github_pat_ 均可
    python3 scripts/github_release_ipa.py --repo my-copilot

参数：
    --repo NAME        仓库名（默认 copilot-dual-ai）
    --owner OWNER      仓库归属（默认取 token 对应的账号）
    --private          建私有仓库（默认公开，公开仓库用 macOS runner 不吃免费额度）
    --existing         仓库已存在，跳过创建（fine-grained token 常用）
    --version X.Y.Z    打进 IPA 的版本号（默认 1.0.0）

Token 权限（fine-grained PAT）：
    Repository permissions → Contents: Read and write
                            → Workflows: Read and write
fine-grained PAT 通常没有「建仓库」权限：先在浏览器里手动建一个空仓库，
再运行本脚本并加上 --existing --owner <你的用户名> --repo <仓库名> 即可。
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

API = "https://api.github.com"
ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"


def log(msg):
    print("[*] %s" % msg, flush=True)


def die(msg, code=1):
    print("[x] %s" % msg, file=sys.stderr, flush=True)
    sys.exit(code)


def api(method, path, token, payload=None, timeout=60):
    url = path if path.startswith("http") else API + path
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
            return e.code, {"message": body[:500]}
    except urllib.error.URLError as e:
        die("网络错误：%s" % e)


def git(*args, **kwargs):
    return subprocess.run(["git"] + list(args), cwd=str(ROOT), **kwargs)


def get_owner(token, explicit):
    if explicit:
        return explicit
    status, body = api("GET", "/user", token)
    if status != 200:
        die("无法读取 token 对应账号（HTTP %s）：%s" % (status, body.get("message", "")))
    return body["login"]


def ensure_repo(token, owner, name, private, existing):
    if existing:
        log("使用已存在的仓库 %s/%s" % (owner, name))
        return
    status, body = api("POST", "/user/repos", token, {
        "name": name,
        "private": bool(private),
        "auto_init": False,
        "description": "DeepSeek + MiniMax 双模型 collaborative iOS App",
    })
    if status == 201:
        log("已创建仓库 %s/%s（%s）" % (owner, name, "私有" if private else "公开"))
        return
    if status == 422:
        log("仓库 %s/%s 已存在，直接使用" % (owner, name))
        return
    log("创建仓库失败（HTTP %s）：%s" % (status, body.get("message", "")))
    log("fine-grained token 一般没有「建仓库」权限：请在浏览器手动新建一个空仓库，")
    log("再运行本脚本并加上 --existing --owner %s --repo <仓库名>" % owner)
    die("需要手动建仓库后重试", 2)


def push_code(token, owner, name):
    log("推送代码到 %s/%s" % (owner, name))
    remote = "https://x-access-token:%s@github.com/%s/%s.git" % (token, owner, name)

    if not (ROOT / ".git").exists():
        git("-q", "init")
    # 直接把 HEAD 指到 refs/heads/main：对尚无提交的仓库同样安全
    git("symbolic-ref", "HEAD", "refs/heads/main", check=False)

    git("add", "-A")
    git("-c", "user.email=bot@local", "-c", "user.name=CoPilot Bot",
        "commit", "-m", "feat: 双模型协同 iOS App（未签名 IPA 流水线）", check=False)

    git("remote", "remove", "origin", check=False)
    git("remote", "add", "origin", remote)
    git("push", "-u", "origin", "main", "--force")
    log("代码已推送")


def list_run_ids(token, owner, name):
    status, body = api("GET", "/repos/%s/%s/actions/runs?per_page=20" % (owner, name), token)
    if status != 200:
        return set()
    return {r["id"] for r in body.get("workflow_runs", [])}


def dispatch(token, owner, name, version):
    path = "/repos/%s/%s/actions/workflows/ios-unsigned-ipa.yml/dispatches" % (owner, name)
    payload = {"ref": "main", "inputs": {"version": version}}
    for attempt in range(1, 13):
        status, body = api("POST", path, token, payload)
        if status in (204, 201):
            log("已触发 workflow_dispatch")
            return
        if status == 404:
            log("工作流还没注册好（第 %d/12 次重试）…" % attempt)
            time.sleep(5)
            continue
        log("触发失败（HTTP %s）：%s" % (status, body.get("message", "")))
        die("触发工作流失败", 3)
    die("工作流始终没有注册，检查 .github/workflows/ios-unsigned-ipa.yml 是否在 main 分支上", 3)


def wait_for_run(token, owner, name, known_ids, timeout=2400):
    waited = 0
    run_id = None
    while waited < timeout:
        status, body = api("GET", "/repos/%s/%s/actions/runs?event=workflow_dispatch&per_page=10" % (owner, name), token)
        if status == 200:
            for run in body.get("workflow_runs", []):
                if run["id"] not in known_ids and run.get("head_branch") == "main":
                    run_id = run["id"]
                    break
        if run_id:
            break
        time.sleep(5)
        waited += 5
    if not run_id:
        die("没找到触发后的运行记录（工作流文件是否在 main 分支上？）")

    log("运行 ID %s，等待编译（最多 %d 秒）" % (run_id, timeout))
    waited = 0
    while waited < timeout:
        status, body = api("GET", "/repos/%s/%s/actions/runs/%s" % (owner, name, run_id), token)
        if status != 200:
            die("查询运行状态失败：%s" % body.get("message", ""))
        if body.get("status") == "completed":
            conclusion = body.get("conclusion")
            log("运行结束：%s" % conclusion)
            if conclusion != "success":
                die("编译失败，去 Actions 页面看日志；也可以本地复现："
                    "bash scripts/build_unsigned_ipa.sh", 4)
            return run_id
        time.sleep(20)
        waited += 20
        if waited % 120 == 0:
            log("...仍在编译（%d/%d 秒）" % (waited, timeout))
    die("等待超时", 5)


def download_artifact(token, owner, name, run_id):
    status, body = api("GET", "/repos/%s/%s/actions/runs/%s/artifacts" % (owner, name, run_id), token)
    if status != 200 or not body.get("artifacts"):
        die("没有找到构建产物")
    artifact = body["artifacts"][0]
    log("下载 artifact：%s（%.1f KB）" % (artifact["name"], artifact.get("size_in_bytes", 0) / 1024.0))

    DIST.mkdir(exist_ok=True)
    zip_path = DIST / "artifact.zip"
    # 用 curl 下载：跨域重定向时不会把 Authorization 头带到对象存储
    result = subprocess.run([
        "curl", "-sSL", "-o", str(zip_path),
        "-H", "Authorization: Bearer %s" % token,
        "-H", "Accept: application/vnd.github+json",
        "-H", "X-GitHub-Api-Version: 2022-11-28",
        "%s/repos/%s/%s/actions/artifacts/%s/zip" % (API, owner, name, artifact["id"]),
    ])
    if result.returncode != 0 or not zip_path.exists() or zip_path.stat().st_size < 1024:
        die("下载 artifact 失败")

    extract_dir = DIST / "artifact"
    if extract_dir.exists():
        shutil.rmtree(extract_dir)
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(extract_dir)
    ipas = sorted(extract_dir.rglob("*.ipa"))
    if not ipas:
        die("artifact 里没有 .ipa")
    target = DIST / ipas[-1].name
    if target.exists():
        target.unlink()
    shutil.move(str(ipas[-1]), str(target))
    return target


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default="copilot-dual-ai")
    parser.add_argument("--owner", default=None)
    parser.add_argument("--private", action="store_true")
    parser.add_argument("--existing", action="store_true")
    parser.add_argument("--version", default="1.0.0")
    parser.add_argument("--no-push", action="store_true", help="跳过推送（代码已用其它方式上传时）")
    args = parser.parse_args()

    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if not token:
        die("请先设置 GITHUB_TOKEN 环境变量（fine-grained PAT，权限：Contents R/W + Workflows R/W）")
    if not shutil.which("git"):
        die("找不到 git")
    if not shutil.which("curl"):
        die("找不到 curl")

    owner = get_owner(token, args.owner)
    ensure_repo(token, owner, args.repo, args.private, args.existing)
    if not args.no_push:
        push_code(token, owner, args.repo)
    known = list_run_ids(token, owner, args.repo)
    dispatch(token, owner, args.repo, args.version)
    run_id = wait_for_run(token, owner, args.repo, known)
    ipa = download_artifact(token, owner, args.repo, run_id)

    log("完成，未签名 IPA：%s" % ipa)
    print()
    print("下一步（巨魔 TrollStore）：")
    print("  1. 把这个 .ipa 传到手机（Safari 下载 / 文件 App / 微信文件传输助手）")
    print("  2. TrollStore → Settings → 打开 Show Sideloaded Apps")
    print("  3. TrollStore → + → 选中这个 .ipa → Install")


if __name__ == "__main__":
    main()
