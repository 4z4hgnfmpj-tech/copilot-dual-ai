#!/usr/bin/env python3
"""校验 CoPilot.xcodeproj 的结构完整性（不依赖 Xcode）。"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJ = os.path.join(ROOT, "ios", "CoPilot.xcodeproj")
PBX = os.path.join(PROJ, "project.pbxproj")
SCHEME = os.path.join(PROJ, "xcshareddata", "xcschemes", "CoPilot.xcscheme")

errors = []

if not os.path.exists(PBX):
    print("缺少 project.pbxproj，先运行 scripts/gen_xcodeproj.py")
    sys.exit(1)

text = open(PBX, encoding="utf-8").read()

defined = set(re.findall(r"^\t\t([0-9A-F]{24})(?: /\*.*?\*/)? = \{", text, re.M))
referenced = set(re.findall(r"\b([0-9A-F]{24})\b", text))
missing = referenced - defined
if missing:
    errors.append("有 %d 个 UUID 被引用但没有定义：%s" % (len(missing), sorted(missing)[:5]))

# 根对象
m = re.search(r"rootObject = ([0-9A-F]{24})", text)
if not m or m.group(1) not in defined:
    errors.append("rootObject 无效")

# 所有 .swift 文件都要进 Sources 阶段
swift_files = []
for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, "ios", "CoPilot")):
    dirnames[:] = [d for d in dirnames if not d.endswith(".xcassets")]
    for fn in filenames:
        if fn.endswith(".swift"):
            swift_files.append(fn)
sources_phase = re.search(r"isa = PBXSourcesBuildPhase;.*?files = \((.*?)\);", text, re.S)
if not sources_phase:
    errors.append("找不到 PBXSourcesBuildPhase")
else:
    in_phase = set(re.findall(r"/\* (\S+\.swift) in Sources \*/", sources_phase.group(1)))
    missing_swift = set(swift_files) - in_phase
    if missing_swift:
        errors.append("这些 Swift 文件没进 Sources 阶段：%s" % sorted(missing_swift))
    extra = in_phase - set(swift_files)
    if extra:
        errors.append("Sources 阶段里有不存在的文件：%s" % sorted(extra))

# 资源阶段
res_phase = re.search(r"isa = PBXResourcesBuildPhase;.*?files = \((.*?)\);", text, re.S)
if not res_phase or ".xcassets" not in res_phase.group(1):
    errors.append("Assets.xcassets 没进 Resources 阶段")

# Info.plist 存在且被 INFOPLIST_FILE 引用
info = os.path.join(ROOT, "ios", "CoPilot", "Info.plist")
if not os.path.exists(info):
    errors.append("Info.plist 不存在")
elif "INFOPLIST_FILE = CoPilot/Info.plist;" not in text:
    errors.append("INFOPLIST_FILE 配置不对")

# scheme 指向 target
if not os.path.exists(SCHEME):
    errors.append("缺少共享 scheme（xcodebuild -scheme 会失败）")
else:
    scheme_text = open(SCHEME, encoding="utf-8").read()
    ids = set(re.findall(r'BlueprintIdentifier = "([0-9A-F]{24})"', scheme_text))
    if not ids:
        errors.append("scheme 里没有 BlueprintIdentifier")
    for bid in ids:
        if bid not in defined:
            errors.append("scheme 的 BlueprintIdentifier %s 不是工程里的 target" % bid)

if errors:
    print("校验未通过：")
    for e in errors:
        print("  ✗", e)
    sys.exit(1)

print("✓ 工程结构校验通过（%d 个对象，%d 个 Swift 文件）" % (len(defined), len(swift_files)))
