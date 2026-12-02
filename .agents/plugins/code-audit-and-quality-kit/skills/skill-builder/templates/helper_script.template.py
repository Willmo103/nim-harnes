#!/usr/bin/env python3
"""
Helper Script Template for Agent Skills
=======================================
Zero-dependency, cross-platform CLI helper template using pathlib and argparse.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path


def run_check(target: Path) -> dict[str, object]:
    """Inspect target path and return structured status."""
    exists = target.exists()
    return {
        "target": str(target.resolve()) if exists else str(target),
        "exists": exists,
        "status": "ok" if exists else "missing",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Skill helper script template.")
    parser.add_argument("--target", type=Path, default=Path("."), help="Target path to inspect")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    parser.add_argument("--self-test", action="store_true", help="Run built-in self-test")
    args = parser.parse_args()

    if args.self_test:
        res = run_check(Path(__file__))
        assert res["exists"] is True
        print("[OK] Self-test passed.")
        return 0

    result = run_check(args.target)
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(f"[{str(result['status']).upper()}] Target: {result['target']}")
    return 0 if result["exists"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
