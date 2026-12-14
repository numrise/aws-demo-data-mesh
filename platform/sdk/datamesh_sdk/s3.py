"""S3 access that works the same against AWS and LocalStack.

Set AWS_ENDPOINT_URL=http://localhost:4566 for LocalStack (the Makefile does).
Without it, boto3 uses the normal AWS credential chain.
"""

import os
from urllib.parse import urlparse

import boto3
from botocore.config import Config


def s3_client():
    endpoint = os.environ.get("AWS_ENDPOINT_URL")
    if endpoint:
        return boto3.client(
            "s3",
            endpoint_url=endpoint,
            region_name=os.environ.get("AWS_DEFAULT_REGION", "us-east-1"),
            config=Config(s3={"addressing_style": "path"}),
        )
    return boto3.client("s3")


def split_s3_uri(uri: str) -> tuple[str, str]:
    """s3://bucket/a/b/ -> ("bucket", "a/b/")"""
    parsed = urlparse(uri)
    if parsed.scheme != "s3":
        raise ValueError(f"Not an S3 URI: {uri}")
    return parsed.netloc, parsed.path.lstrip("/")
