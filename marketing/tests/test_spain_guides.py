"""The three Spain guides added 2026-12-25, and the corrected NLV guide."""
import json
import re
from pathlib import Path

import pytest

SITE = Path(__file__).resolve().parents[1] / "landing-page"
GUIDES = ["spain-digital-nomad-visa-americans", "spain-visa-fbi-background-check-apostille",
          "spain-after-you-arrive-tie-padron"]


def read(slug):
    return (SITE / "blog" / f"{slug}.html").read_text(encoding="utf-8")


@pytest.mark.parametrize("slug", GUIDES)
def test_guide_is_complete_and_linked(slug):
    html = read(slug)
    url = f"https://getgothere.app/blog/{slug}.html"
    assert f'<link rel="canonical" href="{url}">' in html
    assert html.count("<h1>") == 1
    blocks = [json.loads(b) for b in re.findall(r'<script type="application/ld\+json">(.*?)</script>', html, re.S)]
    assert {"Article", "FAQPage"} <= {b["@type"] for b in blocks}
    assert url in (SITE / "sitemap.xml").read_text(encoding="utf-8")
    assert f"/blog/{slug}.html" in (SITE / "blog" / "index.html").read_text(encoding="utf-8")
    assert html.count('data-partner="grupo_abrazo"') == 1
    assert "genki" not in html and "Free for Spain" not in html


@pytest.mark.parametrize("slug", GUIDES + ["spain-non-lucrative-visa-2026"])
def test_internal_links_exist(slug):
    for href in re.findall(r'href="(/[^"#?]*)"', read(slug)):
        target = SITE / href.lstrip("/")
        assert (target / "index.html").exists() if href.endswith("/") else target.exists(), href


def test_nlv_guide_keeps_the_corrected_facts():
    html = read("spain-non-lucrative-visa-2026")
    for wrong in ("12–18 weeks", "older than 90 days", "1 in 4", "Cigna Global"):
        assert wrong not in html, wrong
    assert "older than 6 months" in html and "183 days" in html
