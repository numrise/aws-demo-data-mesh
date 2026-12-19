#!/usr/bin/env python3
"""Preflight for TARGET=aws: stop unless the credentials match AWS_ACCOUNT_ID.

Every Terraform stack also pins `allowed_account_ids`, so a wrong profile
fails twice. This check fails earlier, with a clearer message.
"""

import os
import sys

import boto3
from botocore.exceptions import BotoCoreError, ClientError


def main() -> None:
    expected = os.environ.get("AWS_ACCOUNT_ID", "")
    region = os.environ.get("AWS_REGION", "")
    if not expected or not region:
        sys.exit(
            "TARGET=aws needs AWS_ACCOUNT_ID and AWS_REGION, for example:\n"
            "  make demo TARGET=aws AWS_PROFILE=sandbox AWS_ACCOUNT_ID=111122223333 AWS_REGION=eu-west-1"
        )
    try:
        identity = boto3.client("sts", region_name=region).get_caller_identity()
    except (BotoCoreError, ClientError) as e:
        sys.exit(f"No usable AWS credentials ({e}). Log in first, e.g. `aws sso login --profile <name>`.")

    if identity["Account"] != expected:
        sys.exit(
            f"Credentials are for account {identity['Account']}, not AWS_ACCOUNT_ID={expected}. "
            "Check AWS_PROFILE."
        )
    print(f"AWS account {identity['Account']}, Region {region}, as {identity['Arn']}")


if __name__ == "__main__":
    main()
