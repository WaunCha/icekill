"""ICEKILL orchestrator.

Consumes Security Hub finding-import events (delivered via EventBridge)
for the S3.8 and EC2.2 controls, from any account in the organization
once Security Hub's delegated-administrator aggregation is configured
(see docs/plan-phase3.md). What happens next depends on REMEDIATION_MODE:

- detect: logs the action that would be taken, marks the finding
  NOTIFIED. Never mutates anything, never assumes a role.
- contain: assumes icekill-<ENVIRONMENT>-spoke-remediation in the
  finding's own account (AwsAccountId, not necessarily this Lambda's own
  account) and in the finding's own region, and starts the matching SSM
  Automation document there. Once started, marks the finding NOTIFIED,
  never RESOLVED: starting a fix does not prove it worked. Security Hub
  sets RESOLVED itself when the control next passes. If the start fails
  (the assume or the SSM call errors), does not call BatchUpdateFindings
  at all, so the finding's status is left as it was.
- auto: reserved for a later phase. Logs "not implemented", marks
  NOTIFIED, mutates nothing, same as Phase 1.

See docs/plan-phase3.md and CLAUDE.md in the repo root for the full
contract this handler implements.

boto3 and the standard library only. No third-party dependencies: see the
"Windows constraints" section of CLAUDE.md for why.
"""

from __future__ import annotations

import json
import logging
import os
from datetime import datetime, timedelta, timezone
from typing import Any

import boto3

logger = logging.getLogger()
logger.setLevel(os.environ.get("LOG_LEVEL", "INFO").upper())

securityhub = boto3.client("securityhub")
sts = boto3.client("sts")

# Human-readable description of the fix each control's SSM Automation
# document performs (see modules/remediation-s3-public-access and
# modules/remediation-ec2-default-sg). Used in detect mode's log line.
CONTROL_ACTIONS: dict[str, str] = {
    "S3.8": "would call s3:PutPublicAccessBlock (block all public access) on",
    "EC2.2": "would call ec2:RevokeSecurityGroupIngress/RevokeSecurityGroupEgress on",
}

# Maps a control ID to the suffix in its SSM Automation document's name
# (icekill-<environment>-remediate-<suffix>). An explicit dict rather
# than a generic string transform of control_id, so a future control
# with an unexpected format can't silently produce a wrong document
# name; see modules/remediation-s3-public-access and
# modules/remediation-ec2-default-sg for the documents themselves.
CONTROL_DOCUMENT_SUFFIXES: dict[str, str] = {
    "S3.8": "s3-8",
    "EC2.2": "ec2-2",
}

# Security Hub allows at most 100 findings per BatchUpdateFindings call,
# and every finding in one call must share the same ProductArn.
MAX_BATCH_SIZE = 100

# Named per CLAUDE.md's workflow-status contract, not just inlined
# string literals, so the reasoning behind each one is traceable back
# here instead of scattered across call sites.
WORKFLOW_STATUS_DETECT = "NOTIFIED"
WORKFLOW_STATUS_CONTAIN_STARTED = "NOTIFIED"
WORKFLOW_STATUS_NOT_IMPLEMENTED = "NOTIFIED"

# Written to the finding's Note.UpdatedBy, and read back by
# _should_contain to tell "only logged so far" from "fix already started".
NOTE_AUTHOR_LOGGED = "icekill-orchestrator"
NOTE_AUTHOR_CONTAIN = "icekill-containment"

# Every BatchUpdateFindings call makes Security Hub emit another Imported
# event, including the one contain mode makes after starting a fix. This
# window is what stops that event from starting the fix again, forever.
# Past it, a finding that is still FAILED means the fix did not work, so
# the next event (Security Hub rechecks at least daily) retries it.
CONTAIN_RETRY_AFTER = timedelta(hours=1)


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    # Read fresh per invocation rather than caching at import time: keeps
    # the branching logic easy to unit test (no module reload needed to
    # exercise a different mode) and avoids any import-time coupling.
    mode = os.environ.get("REMEDIATION_MODE", "detect")
    environment = os.environ.get("ENVIRONMENT", "dev")
    findings = _extract_findings(event)
    log_stream = getattr(context, "log_stream_name", "unknown")

    processed: list[dict[str, str | None]] = []
    for finding in findings:
        try:
            if mode == "contain" and not _should_contain(finding):
                logger.info(
                    json.dumps({"event": "finding_skipped", "mode": mode, "finding_id": finding["Id"]})
                )
                continue
            processed.append(_process_finding(finding, mode, environment))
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

    _update_workflow_status(processed, log_stream, mode)

    return {"processed": len(processed), "mode": mode}


def _extract_findings(event: dict[str, Any]) -> list[dict[str, Any]]:
    return event.get("detail", {}).get("findings", [])


def _should_contain(finding: dict[str, Any]) -> bool:
    """Whether contain mode should act on this finding now.

    NEW findings: always. NOTIFIED findings: only if this orchestrator
    set that status, either in detect mode (logged, never fixed) or in
    contain mode longer than CONTAIN_RETRY_AFTER ago (the fix did not
    work). A NOTIFIED set by a person or another tool is left to them.
    """
    status = finding.get("Workflow", {}).get("Status", "NEW")
    if status == "NEW":
        return True
    if status != "NOTIFIED":
        return False

    note = finding.get("Note") or {}
    if note.get("UpdatedBy") == NOTE_AUTHOR_LOGGED:
        return True
    if note.get("UpdatedBy") != NOTE_AUTHOR_CONTAIN:
        return False

    try:
        started = datetime.fromisoformat(note["UpdatedAt"].replace("Z", "+00:00"))
        return datetime.now(timezone.utc) - started >= CONTAIN_RETRY_AFTER
    except (KeyError, AttributeError, TypeError, ValueError):
        # Unknown age: skip. Acting could loop, see CONTAIN_RETRY_AFTER.
        return False


def _process_finding(finding: dict[str, Any], mode: str, environment: str) -> dict[str, str | None]:
    control_id = finding["Compliance"]["SecurityControlId"]
    resource_arn = finding["Resources"][0]["Id"]
    finding_id = finding["Id"]
    product_arn = finding["ProductArn"]
    account_id = finding["AwsAccountId"]
    # With cross-region aggregation the finding may come from a region
    # other than this Lambda's. None falls back to the Lambda's region.
    region = finding.get("Region") or finding["Resources"][0].get("Region")

    record = {
        "event": "remediation_decision",
        "mode": mode,
        "control_id": control_id,
        "resource_arn": resource_arn,
        "finding_id": finding_id,
        "account_id": account_id,
        "region": region,
    }

    if mode == "detect":
        action = CONTROL_ACTIONS.get(control_id, "no remediation mapped for this control")
        record["action"] = f"{action} {resource_arn}"
        logger.info(json.dumps(record))
        workflow_status = WORKFLOW_STATUS_DETECT

    elif mode == "contain":
        workflow_status = _invoke_containment(
            control_id, resource_arn, account_id, region, environment, record
        )

    else:
        # auto: accepted by the variable contract, not yet implemented.
        # No mutation happens here regardless.
        record["action"] = "not implemented"
        record["requested_mode"] = mode
        logger.warning(json.dumps(record))
        workflow_status = WORKFLOW_STATUS_NOT_IMPLEMENTED

    return {"finding_id": finding_id, "product_arn": product_arn, "workflow_status": workflow_status}


def _spoke_role_arn(account_id: str, environment: str) -> str:
    """The spoke role ARN convention. See modules/spoke-remediation-role
    and docs/plan-phase3.md §4: the role name is load-bearing and must
    stay in sync with that module's aws_iam_role.spoke_remediation.name.
    """
    return f"arn:aws:iam::{account_id}:role/icekill-{environment}-spoke-remediation"


def _invoke_containment(
    control_id: str,
    resource_arn: str,
    account_id: str,
    region: str | None,
    environment: str,
    record: dict[str, Any],
) -> str | None:
    """Assumes the target account's spoke role and starts its local
    SSM Automation document for control_id, in the finding's region.

    Returns the workflow status to apply: NOTIFIED once started, None on
    any failure (unknown control, the assume-role call failing, the SSM
    call itself erroring). None means "do not call BatchUpdateFindings
    for this finding at all" per the contract in CLAUDE.md.
    """
    suffix = CONTROL_DOCUMENT_SUFFIXES.get(control_id)
    if not suffix:
        record["action"] = "no automation document naming convention for this control"
        logger.warning(json.dumps(record))
        return None

    document_name = f"icekill-{environment}-remediate-{suffix}"
    role_arn = _spoke_role_arn(account_id, environment)

    # Deliberately broad: assuming the spoke role (wrong account, role
    # doesn't exist, trust denied), building parameters (ValueError for
    # a malformed resource ARN), and the SSM call itself
    # (ClientError/BotoCoreError) are all treated identically here, per
    # the same "one finding's failure should not look like a false
    # success" reasoning as the rest of this handler.
    try:
        spoke_ssm = _assume_spoke_ssm_client(role_arn, region)
        parameters = _automation_parameters(control_id, resource_arn)
        response = spoke_ssm.start_automation_execution(
            DocumentName=document_name,
            Parameters=parameters,
        )
    except Exception as exc:  # noqa: BLE001 - see comment above
        record["action"] = "failed to invoke automation"
        record["automation_document"] = document_name
        record["spoke_role_arn"] = role_arn
        record["error"] = str(exc)
        logger.error(json.dumps(record))
        return None

    record["action"] = f"invoked {document_name} via {role_arn}"
    record["automation_execution_id"] = response["AutomationExecutionId"]
    logger.info(json.dumps(record))
    return WORKFLOW_STATUS_CONTAIN_STARTED


def _assume_spoke_ssm_client(role_arn: str, region: str | None):
    """Assumes role_arn and returns an SSM client for region, scoped to
    that session's credentials. Used even when the target account is this
    Lambda's own account (a single-account deployment's spoke role
    trusts itself): one code path for both topologies, not a
    same-account special case. See docs/plan-phase3.md §3 and §6.
    """
    credentials = sts.assume_role(
        RoleArn=role_arn,
        RoleSessionName="icekill-orchestrator",
    )["Credentials"]

    session = boto3.Session(
        aws_access_key_id=credentials["AccessKeyId"],
        aws_secret_access_key=credentials["SecretAccessKey"],
        aws_session_token=credentials["SessionToken"],
        region_name=region,
    )
    return session.client("ssm")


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


def _update_workflow_status(
    processed: list[dict[str, str | None]], log_stream: str, mode: str
) -> None:
    # Findings with no status decision (contain-mode failures, or
    # findings for an unrecognized control) are left untouched on
    # purpose, rather than getting swept under a status update that
    # describes something that didn't happen.
    actionable = [item for item in processed if item["workflow_status"] is not None]
    if not actionable:
        return

    contain = mode == "contain"
    note_author = NOTE_AUTHOR_CONTAIN if contain else NOTE_AUTHOR_LOGGED
    outcome = "remediation started" if contain else "logged, no action taken"

    # Grouped by (product_arn, workflow_status): BatchUpdateFindings
    # applies one Workflow.Status per call, and separately requires
    # every finding in one call to share a ProductArn.
    groups: dict[tuple[str, str], list[dict[str, str | None]]] = {}
    for item in actionable:
        key = (item["product_arn"], item["workflow_status"])
        groups.setdefault(key, []).append(item)

    for (product_arn, status), items in groups.items():
        note_text = f"ICEKILL orchestrator: {outcome}. See CloudWatch log stream {log_stream}."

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
                Note={"Text": note_text, "UpdatedBy": note_author},
            )
