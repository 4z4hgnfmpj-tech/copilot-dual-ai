#!/usr/bin/env python3
"""在电脑上先自检两个 API 是否可用（不用装 App 就能排除大部分问题）。

用法：
    export DEEPSEEK_API_KEY=sk-xxx
    export MINIMAX_API_KEY=eyJ...
    python3 scripts/check_api.py

也可以只测一个：
    python3 scripts/check_api.py --provider deepseek
"""
import argparse
import json
import os
import sys
import urllib.error
import urllib.request

PROVIDERS = {
    "deepseek": {
        "name": "DeepSeek",
        "base": os.environ.get("DEEPSEEK_BASE_URL", "https://api.deepseek.com/v1"),
        "model": os.environ.get("DEEPSEEK_MODEL", "deepseek-v4-flash"),
        "key_env": "DEEPSEEK_API_KEY",
    },
    "minimax": {
        "name": "MiniMax",
        "base": os.environ.get("MINIMAX_BASE_URL", "https://api.minimaxi.com/v1"),
        "model": os.environ.get("MINIMAX_MODEL", "MiniMax-M4"),
        "key_env": "MINIMAX_API_KEY",
    },
}


def post_json(url, headers, payload, timeout=60):
    data = json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(url, data=data, headers=headers, method="POST")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.status, json.loads(response.read().decode("utf-8"))


def get_json(url, headers, timeout=30):
    request = urllib.request.Request(url, headers=headers, method="GET")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.status, json.loads(response.read().decode("utf-8"))


def check(provider_key):
    conf = PROVIDERS[provider_key]
    api_key = os.environ.get(conf["key_env"], "").strip()
    print("=" * 56)
    print("%s  (%s)" % (conf["name"], conf["base"]))
    print("模型：%s" % conf["model"])
    if not api_key:
        print("✗ 环境变量 %s 没设置，跳过。" % conf["key_env"])
        return False
    print("Key：%s...%s" % (api_key[:6], api_key[-4:]))

    headers = {"Authorization": "Bearer " + api_key, "Content-Type": "application/json"}

    try:
        status, body = get_json(conf["base"].rstrip("/") + "/models", headers)
        models = [m.get("id") for m in body.get("data", []) if m.get("id")]
        print("✓ /models 可用（%d 个模型）" % len(models))
        if models and conf["model"] not in models:
            print("  ⚠ 模型 %s 不在列表里，可用：%s" % (conf["model"], ", ".join(models[:8])))
    except urllib.error.HTTPError as e:
        print("✗ /models 返回 HTTP %s：%s" % (e.code, e.read()[:200].decode("utf-8", "ignore")))
    except Exception as e:
        print("• /models 不可用：%s" % e)

    payload = {
        "model": conf["model"],
        "messages": [{"role": "user", "content": "用一句话介绍你自己"}],
        "max_tokens": 64,
        "temperature": 0,
        "stream": False,
    }
    if provider_key == "deepseek":
        payload["thinking"] = {"type": "disabled"}
    try:
        status, body = post_json(conf["base"].rstrip("/") + "/chat/completions", headers, payload)
        content = ""
        choices = body.get("choices") or []
        if choices:
            content = (choices[0].get("message") or {}).get("content") or ""
        print("✓ chat/completions 可用")
        print("  回复：%s" % content[:120].replace("\n", " "))
        usage = body.get("usage") or {}
        if usage:
            print("  用量：%s" % json.dumps(usage, ensure_ascii=False))
        return True
    except urllib.error.HTTPError as e:
        detail = e.read()[:400].decode("utf-8", "ignore")
        print("✗ chat/completions 返回 HTTP %s：%s" % (e.code, detail))
        return False
    except Exception as e:
        print("✗ 请求失败：%s" % e)
        return False


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--provider", choices=sorted(PROVIDERS.keys()), help="只测指定供应商")
    args = parser.parse_args()

    targets = [args.provider] if args.provider else sorted(PROVIDERS.keys())
    results = [check(t) for t in targets]
    print("=" * 56)
    ok = sum(1 for r in results if r)
    print("结果：%d/%d 个供应商可用" % (ok, len(results)))
    sys.exit(0 if ok == len(results) else 1)


if __name__ == "__main__":
    main()
