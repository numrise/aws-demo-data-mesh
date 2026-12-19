"""AWS access that works the same against a real AWS account and LocalStack.

Environment (the Makefile sets it for each TARGET):

- AWS_ENDPOINT_URL: http://localhost:4566 for LocalStack. Unset on AWS, where
  boto3 uses the normal credential chain (AWS_PROFILE, SSO, environment...).
- AWS_REGION / AWS_DEFAULT_REGION: the Region of the mesh.
- DATA_MESH_PLATFORM_PROFILE: aws, localstack or localstack-pro. Defaults to
  aws without an endpoint, localstack with one.
- DATA_MESH_ROLE: optional IAM role name to assume, e.g. sales-data-producer
  or cross-domain-analytics-analyst. On AWS it makes each job act with its
  domain's least-privilege role instead of the caller's own credentials.
"""

from __future__ import annotations

import os
from functools import lru_cache
from urllib.parse import urlparse

import boto3
from botocore.config import Config


def endpoint_url() -> str | None:
    return os.environ.get("AWS_ENDPOINT_URL") or None


def region() -> str:
    return os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "us-east-1"


def platform_profile() -> str:
    default = "localstack" if endpoint_url() else "aws"
    return os.environ.get("DATA_MESH_PLATFORM_PROFILE", default)


@lru_cache(maxsize=None)
def session() -> boto3.Session:
    """A boto3 session, with DATA_MESH_ROLE assumed if it is set."""
    base = boto3.Session(region_name=region())
    role = os.environ.get("DATA_MESH_ROLE")
    if not role:
        return base

    sts = base.client("sts", endpoint_url=endpoint_url())
    caller = sts.get_caller_identity()
    partition = caller["Arn"].split(":")[1]
    creds = sts.assume_role(
        RoleArn=f"arn:{partition}:iam::{caller['Account']}:role/{role}",
        RoleSessionName=f"datamesh-{role}"[:64],
    )["Credentials"]
    return boto3.Session(
        aws_access_key_id=creds["AccessKeyId"],
        aws_secret_access_key=creds["SecretAccessKey"],
        aws_session_token=creds["SessionToken"],
        region_name=region(),
    )


def client(service: str):
    kwargs = {"endpoint_url": endpoint_url()}
    if service == "s3" and endpoint_url():
        kwargs["config"] = Config(s3={"addressing_style": "path"})
    return session().client(service, **kwargs)


def s3_client():
    return client("s3")


@lru_cache(maxsize=None)
def bucket_suffix() -> str:
    """-<account>-<region>-an on AWS (account regional namespace), else empty.

    Must match the data-product-bucket module and the bootstrap stack.
    """
    if platform_profile() != "aws":
        return ""
    account = client("sts").get_caller_identity()["Account"]
    return f"-{account}-{region()}-an"


def physical_bucket(logical: str) -> str:
    """Descriptors use logical names (dev-sales-orders-dp); S3 needs the real one."""
    return f"{logical}{bucket_suffix()}"


def split_s3_uri(uri: str) -> tuple[str, str]:
    """s3://bucket/a/b/ -> ("bucket", "a/b/"), bucket name as written."""
    parsed = urlparse(uri)
    if parsed.scheme != "s3":
        raise ValueError(f"Not an S3 URI: {uri}")
    return parsed.netloc, parsed.path.lstrip("/")


def resolve_s3_uri(uri: str) -> tuple[str, str]:
    """Like split_s3_uri, with the logical bucket turned into the physical one."""
    bucket, prefix = split_s3_uri(uri)
    return physical_bucket(bucket), prefix
