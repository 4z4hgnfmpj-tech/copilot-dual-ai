#!/usr/bin/env python3
"""生成 App 图标（1024x1024 PNG）。"""
import os
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, FancyArrowPatch

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "ios", "CoPilot", "Resources", "Assets.xcassets",
                   "AppIcon.appiconset", "AppIcon-1024.png")

W = H = 1024
fig = plt.figure(figsize=(10.24, 10.24), dpi=100)
ax = fig.add_axes([0, 0, 1, 1])
ax.set_xlim(0, 1)
ax.set_ylim(0, 1)
ax.axis("off")
fig.patch.set_facecolor("#0B1220")

# 背景渐变
ny, nx = 512, 512
grad = np.zeros((ny, nx, 3))
top = np.array([0.07, 0.10, 0.18])
bottom = np.array([0.04, 0.06, 0.11])
for i in range(ny):
    t = i / (ny - 1)
    row = top * (1 - t) + bottom * t
    grad[i, :, :] = row
ax.imshow(grad, extent=[0, 1, 0, 1], origin="upper", aspect="auto", zorder=0)

# 两个交叠的圆 = 两个模型
ax.add_patch(Circle((0.37, 0.52), 0.215, color="#2F7BFF", alpha=0.92, zorder=2))
ax.add_patch(Circle((0.63, 0.52), 0.215, color="#8B5CF6", alpha=0.92, zorder=2))

# 双向循环箭头 = 协同
ax.add_patch(FancyArrowPatch((0.40, 0.66), (0.60, 0.66),
                             connectionstyle="arc3,rad=-0.35",
                             arrowstyle="-|>,head_width=0.035,head_length=0.06",
                             color="white", lw=5, zorder=4))
ax.add_patch(FancyArrowPatch((0.60, 0.38), (0.40, 0.38),
                             connectionstyle="arc3,rad=-0.35",
                             arrowstyle="-|>,head_width=0.035,head_length=0.06",
                             color="white", lw=5, zorder=4))

os.makedirs(os.path.dirname(OUT), exist_ok=True)
fig.savefig(OUT, dpi=100, facecolor=fig.get_facecolor())
print("图标已生成：%s" % OUT)
