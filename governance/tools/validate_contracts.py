#!/usr/bin/env python3
"""Check every data contract against the organisation's contract schema.

Usage: validate_contracts.py [contract.yaml ...]
With no argument, checks domains/*/contracts/*.yaml.
"""

import json
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / "governance/standards/data-contract-schema.json"


def main(paths: list[str]) -> int:
    validator = Draft202012Validator(json.loads(SCHEMA.read_text()))
    files = [Path(p) for p in paths] or sorted(ROOT.glob("domains/*/contracts/*.yaml"))
    failed = 0
    for f in files:
        contract = yaml.safe_load(f.read_text())
        errors = sorted(validator.iter_errors(contract), key=lambda e: list(e.path))
        if errors:
            failed += 1
            print(f"FAIL {f}")
            for e in errors:
                where = "/".join(map(str, e.path)) or "(root)"
                print(f"     {where}: {e.message}")
        else:
            print(f"PASS {f}")
    print(f"\n{len(files) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
