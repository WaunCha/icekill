"""KILLICE orchestrator.

Consumes Security Hub finding-import events (delivered via EventBridge)
for the S3.8 and EC2.2 controls. What happens next depends on
REMEDIATION_MODE:

- detect: logs the action that would be taken, marks the finding
  NOTIFIED. Never mutates anything.
- contain: invokes the matching SSM Automation document for real. On
  success, marks the finding RESOLVED. On failure (the SSM call errors,
  or no document is configured for the control), leaves the finding NEW
  and does not call BatchUpdateFindings at all, so it stays visible as
  needing attention.
- auto: reserved for a later phase. Logs "not implemented", marks
  NOTIFIED, mutates nothing, same as Phase 1.

See docs/plan-phase2.md and CLAUDE.md in the repo root for the full
contract this handler implements.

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
ssm = boto3.client("ssm")

# Human-readable description of the fix each control's SSM Automation
# document performs (see modules/remediation-s3-public-access and
# modules/remediation-ec2-default-sg). Used in detect mode's log line.
CONTROL_ACTIONS: dict[str, str] = {
    "S3.8": "would call s3:PutPublicAccessBlock (block all public access) on",
    "EC2.2": "would call ec2:RevokeSecurityGroupIngress/RevokeSecurityGroupEgress on",
}

# Security Hub allows at most 100 findings per BatchUpdateFindings call,
# and every finding in one call must share the same ProductArn.
MAX_BATCH_SIZE = 100

# Named per CLAUDE.md's workflow-status contract, not just inlined
# string literals, so the reasoning behind each one is traceable back
# here instead of scattered across call sites.
WORKFLOW_STATUS_DETECT = "NOTIFIED"
WORKFLOW_STATUS_CONTAIN_SUCCESS = "RESOLVED"
WORKFLOW_STATUS_NOT_IMPLEMENTED = "NOTIFIED"


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    # Read fresh per invocation rather than caching at import time: keeps
    # the branching logic easy to unit test (no module reload needed to
    # exercise a different mode) and avoids any import-time coupling.
    mode = os.environ.get("REMEDIATION_MODE", "detect")
    automation_documents = json.loads(os.environ.get("AUTOMATION_DOCUMENTS", "{}"))
    findings = _extract_findings(event)
    log_stream = getattr(context, "log_stream_name", "unknown")

    processed: list[dict[str, str | None]] = []
    for finding in findings:
        try:
            processed.append(_process_finding(finding, mode, automation_documents))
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


def _process_finding(
    finding: dict[str, Any], mode: str, automation_documents: dict[str, str]
) -> dict[str, str | None]:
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
        workflow_status = WORKFLOW_STATUS_DETECT

    elif mode == "contain":
        workflow_status = _invoke_containment(control_id, resource_arn, automation_documents, record)

    else:
        # auto: accepted by the variable contract, not yet implemented.
        # No mutation happens here regardless.
        record["action"] = "not implemented"
        record["requested_mode"] = mode
        logger.warning(json.dumps(record))
        workflow_status = WORKFLOW_STATUS_NOT_IMPLEMENTED

    return {"finding_id": finding_id, "product_arn": product_arn, "workflow_status": workflow_status}


def _invoke_containment(
    control_id: str,
    resource_arn: str,
    automation_documents: dict[str, str],
    record: dict[str, Any],
) -> str | None:
    """Invokes the SSM Automation document mapped to control_id.

    Returns the workflow status to apply: RESOLVED on success, None on
    any failure (unmapped control, malformed resource ARN, the SSM call
    itself erroring). None means "leave this finding NEW, do not call
    BatchUpdateFindings for it at all" per the failure-handling contract
    in CLAUDE.md and docs/plan-phase2.md.
    """
    document_name = automation_documents.get(control_id)
    if not document_name:
        record["action"] = "no automation document configured for this control"
        logger.warning(json.dumps(record))
        return None

    # Deliberately broad: parameter extraction (ValueError, for a
    # control with no known parameter shape) and the SSM API call
    # (ClientError/BotoCoreError, for anything from a permissions issue
    # to a malformed identifier) are both treated identically here, per
    # the same "one finding's failure should not look like a false
    # success" reasoning as the rest of this handler.
    try:
        parameters = _automation_parameters(control_id, resource_arn)
        response = ssm.start_automation_execution(
            DocumentName=document_name,
            Parameters=parameters,
        )
    except Exception as exc:  # noqa: BLE001 - see comment above
        record["action"] = "failed to invoke automation"
        record["automation_document"] = document_name
        record["error"] = str(exc)
        logger.error(json.dumps(record))
        return None

    record["action"] = f"invoked {document_name}"
    record["automation_execution_id"] = response["AutomationExecutionId"]
    logger.info(json.dumps(record))
    return WORKFLOW_STATUS_CONTAIN_SUCCESS


def _automation_parameters(control_id: str, resource_arn: str) -> dict[str, list[str]]:
    """Builds the SSM Automation Parameters payload for one control.

    Each control's document takes a different parameter shape, so this
    is a small explicit mapping rather than a generic one. See
    modules/remediation-s3-public-access and
    modules/remediation-ec2-default-sg for what each document expects.
    """
    if control_id == "S3.8":
        # resource_arn is an S3 bucket ARN: arn:aws:s3:::bucket-name.
        bucket_name = resource_arn.rsplit(":", 1)[-1]
        return {"BucketName": [bucket_name]}

    if control_id == "EC2.2":
        # resource_arn is a security group ARN:
        # arn:aws:ec2:region:account:security-group/sg-xxxx.
        group_id = resource_arn.rsplit("/", 1)[-1]
        return {"GroupId": [group_id]}

    raise ValueError(f"no automation parameter mapping for control {control_id}")


def _update_workflow_status(processed: list[dict[str, str | None]], log_stream: str) -> None:
    # Findings with no status decision (contain-mode failures, or
    # findings for which no automation document is configured) are left
    # untouched on purpose: still NEW, so they surface as needing manual
    # attention rather than getting swept under a status update that
    # didn't actually resolve anything.
    actionable = [item for item in processed if item["workflow_status"] is not None]
    if not actionable:
        return

    # Grouped by (product_arn, workflow_status): BatchUpdateFindings
    # applies one Workflow.Status per call, and separately requires
    # every finding in one call to share a ProductArn.
    groups: dict[tuple[str, str], list[dict[str, str | None]]] = {}
    for item in actionable:
        key = (item["product_arn"], item["workflow_status"])
        groups.setdefault(key, []).append(item)

    for (product_arn, status), items in groups.items():
        note_text = f"KILLICE orchestrator: {status.lower()}. See CloudWatch log stream {log_stream}."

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
                Workflow={"Status": status},
                Note={"Text": note_text, "UpdatedBy": "killice-orchestrator"},
            )
