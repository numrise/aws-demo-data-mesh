"""Read a data product descriptor and its contracts."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parents[3]


def load_yaml(path: Path) -> dict:
    with open(path, encoding="utf-8") as f:
        return yaml.safe_load(f)


@dataclass
class OutputPort:
    name: str
    location: str
    format: str
    partition_by: list[str]
    contract_path: Path
    contract: dict

    @property
    def model_name(self) -> str:
        # Convention enforced by governance: .../curated/<model>/
        return self.location.rstrip("/").split("/")[-1]

    @property
    def model(self) -> dict:
        return self.contract["models"][self.model_name]


@dataclass
class DataProduct:
    domain: str
    name: str
    owner: str
    descriptor: dict
    ports: dict[str, OutputPort]

    @property
    def ref(self) -> str:
        return f"{self.domain}/{self.name}"

    @classmethod
    def load(cls, domain_dir: str | Path) -> "DataProduct":
        domain_dir = Path(domain_dir)
        d = load_yaml(domain_dir / "data-product.yaml")
        ports = {}
        for p in d["spec"]["outputPorts"]:
            contract_path = domain_dir / p["contract"]
            ports[p["name"]] = OutputPort(
                name=p["name"],
                location=p["location"],
                format=p.get("format", "parquet"),
                partition_by=p.get("partitionBy", []),
                contract_path=contract_path,
                contract=load_yaml(contract_path),
            )
        return cls(
            domain=d["metadata"]["domain"],
            name=d["metadata"]["name"],
            owner=d["metadata"]["owner"],
            descriptor=d,
            ports=ports,
        )


def all_products(repo_root: Path = REPO_ROOT) -> list[DataProduct]:
    return [
        DataProduct.load(p.parent)
        for p in sorted((repo_root / "domains").glob("*/data-product.yaml"))
    ]
