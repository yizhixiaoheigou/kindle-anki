#!/usr/bin/env python3
"""Sync shared visual assets and the offline local .apkg converter into site/.

Run after updating plugin/kindleanki.koplugin/web/, assets/brand/, or screenshots/:

    python3 scripts/build-site.py
"""

from __future__ import annotations

import importlib.util
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
SITE_ASSETS = SITE / "assets"

BRAND_COPIES = {
    ROOT / "assets" / "brand" / "favicon.svg": SITE / "favicon.svg",
    ROOT / "assets" / "brand" / "icon.png": SITE_ASSETS / "icon.png",
    ROOT / "assets" / "brand" / "icon-192.png": SITE_ASSETS / "icon-192.png",
    ROOT / "assets" / "brand" / "apple-touch-icon.png": SITE_ASSETS / "apple-touch-icon.png",
}

SCREENSHOT_FILES = (
    "zh-library.png",
    "zh-choice.png",
    "zh-choice-answer.png",
    "zh-page-import.png",
    "zh-page-anki.png",
    "en-library.png",
    "en-choice.png",
    "en-choice-answer.png",
    "en-page-import.png",
    "en-page-anki.png",
)

TOP_BAR_STYLE = """
  .site-backbar {
    display: flex; align-items: center; justify-content: space-between; gap: 12px;
    padding: 10px 0 6px; border-bottom: 1px solid var(--line); margin-bottom: 4px;
    font-size: 13.5px; color: var(--muted);
  }
  .site-backbar a { color: var(--ink); font-weight: 550; text-decoration: none; }
  .site-backbar a:hover { color: var(--action); text-decoration: underline; }
  .site-lang-btn {
    border: 1px solid var(--edge); background: var(--sheet); color: var(--ink);
    border-radius: 8px; padding: 4px 10px; font-size: 12.5px; cursor: pointer;
  }
"""

TOP_BAR_HTML = """<div class="site-backbar">
    <a href="./" id="site-back-link">← 返回 Kindle Anki 官网</a>
    <button type="button" class="site-lang-btn" id="site-lang-toggle">English</button>
  </div>"""

TOP_BAR_SCRIPT = """<script>
(function () {
  var params = new URLSearchParams(location.search);
  var requested = params.get("lang");
  var isEn = requested ? requested === "en" : !/^zh/i.test(navigator.language || "");
  if (isEn) document.documentElement.lang = "en";
  var back = document.getElementById("site-back-link");
  var toggle = document.getElementById("site-lang-toggle");
  if (back) {
    back.href = isEn ? "./?lang=en" : "./?lang=zh";
    back.textContent = isEn ? "← Back to Kindle Anki" : "← 返回 Kindle Anki 官网";
  }
  if (toggle) {
    toggle.textContent = isEn ? "简体中文" : "English";
    toggle.addEventListener("click", function () {
      var next = isEn ? "zh" : "en";
      location.search = "?lang=" + next;
    });
  }
})();
</script>"""


def build_converter_page() -> str:
    spec = importlib.util.spec_from_file_location(
        "build_standalone_html",
        ROOT / "packaging" / "build_standalone_html.py",
    )
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    html = mod.build()
    # Add favicon, site back-link bar, and language switcher before lang.js runs.
    html = html.replace(
        "<title>Kindle Anki 转换器</title>",
        '<title>Kindle Anki · 本地 .apkg 转换器</title>\n<link rel="icon" type="image/svg+xml" href="favicon.svg">',
        1,
    )
    html = html.replace("</style>", TOP_BAR_STYLE + "\n</style>", 1)
    html = html.replace('<div class="wrap">', '<div class="wrap">\n  ' + TOP_BAR_HTML, 1)
    html = html.replace(
        "<script>window.KINDLE_ANKI_STANDALONE = true;</script>",
        TOP_BAR_SCRIPT + "\n<script>window.KINDLE_ANKI_STANDALONE = true;</script>",
        1,
    )
    return html


def main() -> None:
    SITE.mkdir(parents=True, exist_ok=True)
    SITE_ASSETS.mkdir(parents=True, exist_ok=True)
    for src, dst in BRAND_COPIES.items():
        shutil.copy2(src, dst)
    for name in SCREENSHOT_FILES:
        shutil.copy2(ROOT / "screenshots" / name, SITE_ASSETS / name)
    converter_html = build_converter_page()
    (SITE / "converter.html").write_text(converter_html, encoding="utf-8")
    print(f"Synced {len(BRAND_COPIES) + len(SCREENSHOT_FILES)} assets and built site/converter.html ({len(converter_html) // 1024} KB)")


if __name__ == "__main__":
    main()
