"""Heading text and identifiers for the guide index and link checker."""

import re


def plain_title(heading: str) -> str:
    s = heading.strip()
    s = re.sub(r"`([^`]*)`", r"\1", s)
    s = re.sub(r"\[([^\]]+)\]\([^\)]+\)", r"\1", s)
    return s


def slugify(heading: str) -> str:
    # Pandoc preserves the spaces on both sides of removed punctuation.
    s = re.sub(r"\s+", "-", plain_title(heading).lower())
    return re.sub(r"[^\w-]", "", s)
