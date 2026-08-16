"""KILLICE Phase 1 orchestrator.

Consumes Security Hub finding-import events (delivered via EventBridge)
for the S3.8 and EC2.2 controls. For each finding it logs the remediation
action that would be taken and marks the finding NOTIFIED so it does not
re-trigger. It never mutates account resources in Phase 1, regardless of
REMEDIATION_MODE. See docs/plan-phase1.md and CLAUDE.md in the repo root
for the full contract this handler implements.

boto3 and the standard library only. No third-party dependencies: see the
"Windows constraints" section of CLAUDE.md for why.
"""

from __future__ import annotations

import json
import logging
import os
from typing import Any

import boto3

logger = logging.getLogger()
logger.setLevel(os.environ.get("LOG_LEVEL", "INFO").upper())

securityhub = boto3.client("securityhub")

# Human-readable description of the fix each control's SSM Automation
# document performs (see modules/remediation-s3-public-access and
# modules/remediation-ec2-default-sg). Phase 1 never invokes those
# documents; this text only ever reaches a log line.
CONTROL_ACTIONS: dict[str, str] = {
    "S3.8": "would call s3:PutPublicAccessBlock (block all public access) on",
    "EC2.2": "would call ec2:RevokeSecurityGroupIngress/RevokeSecurityGroupEgress on",
}

# Security Hub allows at most 100 findings per BatchUpdateFindings call,
# and every finding in one call must share the same ProductArn.
MAX_BATCH_SIZE = 100

WORKFLOW_STATUS = "NOTIFIED"


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    # Read fresh per invocation rather than caching at import time: keeps
    # the branching logic easy to unit test (no module reload needed to
    # exercise a different mode) and avoids any import-time coupling.
    mode = os.environ.get("REMEDIATION_MODE", "detect")
    findings = _extract_findings(event)
    log_stream = getattr(context, "log_stream_name", "unknown")

    processed: list[dict[str, str]] = []
    for finding in findings:
        try:
            processed.append(_process_finding(finding, mode))
        except (KeyError, TypeError, IndexError) as exc:
            # A malformed finding should not block the rest of the batch.
            logger.error(
                json.dumps(
                    {
                        "event": "finding_parse_error",
                        "error": str(exc),
                        "finding_id": finding.get("Id", "unknown"),
                    }
                )
            )

    _update_workflow_status(processed, log_stream)

    return {"processed": len(processed), "mode": mode}


def _extract_findings(event: dict[str, Any]) -> list[dict[str, Any]]:
    return event.get("detail", {}).get("findings", [])


def _process_finding(finding: dict[str, Any], mode: str) -> dict[str, str]:
    control_id = finding["Compliance"]["SecurityControlId"]
    resource_arn = finding["Resources"][0]["Id"]
    finding_id = finding["Id"]
    product_arn = finding["ProductArn"]

    record = {
        "event": "remediation_decision",
        "mode": mode,
        "control_id": control_id,
        "resource_arn": resource_arn,
        "finding_id": finding_id,
    }

    if mode == "detect":
        action = CONTROL_ACTIONS.get(control_id, "no remediation mapped for this control")
        record["action"] = f"{action} {resource_arn}"
        logger.info(json.dumps(record))
    else:
        # contain / auto: accepted by the variable contract, not yet
        # implemented. No mutation happens here regardless.
        record["action"] = "not implemented in Phase 1"
        record["requested_mode"] = mode
        logger.warning(json.dumps(record))

    return {"finding_id": finding_id, "product_arn": product_arn}


def _update_workflow_status(processed: list[dict[str, str]], log_stream: str) -> None:
    if not processed:
        return

    by_product_arn: dict[str, list[dict[str, str]]] = {}
    for item in processed:
        by_product_arn.setdefault(item["product_arn"], []).append(item)

    note_text = (
        "KILLICE orchestrator (Phase 1): logged intended action, "
        f"see CloudWatch log stream {log_stream}."
    )

    for product_arn, items in by_product_arn.items():
        for start in range(0, len(items), MAX_BATCH_SIZE):
            batch = items[start : start + MAX_BATCH_SIZE]
            identifiers = [
                {"Id": item["finding_id"], "ProductArn": product_arn} for item in batch
            ]
            # A failure here is treated as systemic (permissions,
            # throttling, an identifier shape we didn't anticipate) and is
            # allowed to propagate, so the Lambda invocation shows as
            # failed rather than silently swallowing it.
            securityhub.batch_update_findings(
                FindingIdentifiers=identifiers,
                Workflow={"Status": WORKFLOW_STATUS},
                Note={"Text": note_text, "UpdatedBy": "killice-orchestrator"},
            )
