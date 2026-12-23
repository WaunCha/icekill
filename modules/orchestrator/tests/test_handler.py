"""Unit tests for modules/orchestrator/src/handler.py.

Pure unittest + unittest.mock, no third-party test dependencies, matching
the boto3-plus-stdlib-only constraint the handler itself follows. No real
AWS calls are made: the module-level `securityhub` and `sts` clients are
patched out, and `boto3.Session` (used to build a per-account SSM client
from assumed credentials) is patched so it returns a controlled mock
instead of ever touching real STS/SSM.

Run from the repo root:
    python -m unittest modules.orchestrator.tests.test_handler -v
"""

from __future__ import annotations

import json
import os
import sys
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock, patch

# boto3.client() needs a resolvable region even though no network call
# happens at construction time. Set this before importing handler so the
# module-level `securityhub = boto3.client("securityhub")` line succeeds
# in a bare test environment with no AWS config.
os.environ.setdefault("AWS_DEFAULT_REGION", "us-east-1")

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import handler  # noqa: E402  (path setup must run first)

DEFAULT_ACCOUNT_ID = "123456789012"


def _finding(
    control_id: str,
    finding_id: str = "finding-1",
    resource_arn: str | None = None,
    account_id: str = DEFAULT_ACCOUNT_ID,
) -> dict:
    if resource_arn is None:
        if control_id == "EC2.2":
            resource_arn = f"arn:aws:ec2:us-east-1:{account_id}:security-group/sg-{finding_id}"
        else:
            resource_arn = f"arn:aws:s3:::example-bucket-{finding_id}"

    return {
        "Id": finding_id,
        "ProductArn": "arn:aws:securityhub:us-east-1::product/aws/securityhub",
        "AwsAccountId": account_id,
        "Compliance": {"SecurityControlId": control_id, "Status": "FAILED"},
        "Resources": [{"Id": resource_arn}],
        "RecordState": "ACTIVE",
        "Workflow": {"Status": "NEW"},
    }


def _event(*findings: dict) -> dict:
    return {"detail": {"findings": list(findings)}}


class SpokeAssumeRoleMixin:
    """Shared setUp for anything exercising contain mode: mocks
    securityhub, sts.assume_role, and the boto3.Session(...).client("ssm")
    chain _assume_spoke_ssm_client builds from assumed credentials.
    """

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

        self.sts_patcher = patch.object(handler, "sts", MagicMock())
        self.mock_sts = self.sts_patcher.start()
        self.addCleanup(self.sts_patcher.stop)
        self.mock_sts.assume_role.return_value = {
            "Credentials": {
                "AccessKeyId": "AKIAFAKE",
                "SecretAccessKey": "fake-secret",
                "SessionToken": "fake-token",
            }
        }

        self.mock_spoke_ssm = MagicMock()
        self.mock_spoke_ssm.start_automation_execution.return_value = {
            "AutomationExecutionId": "exec-123"
        }
        self.session_patcher = patch.object(handler.boto3, "Session")
        self.mock_session_cls = self.session_patcher.start()
        self.addCleanup(self.session_patcher.stop)
        self.mock_session_cls.return_value.client.return_value = self.mock_spoke_ssm


class LambdaHandlerModeDispatchTests(SpokeAssumeRoleMixin, unittest.TestCase):
    """One test per remediation_mode branch, per docs/plan-phase3.md."""

    def test_detect_mode_logs_action_never_assumes_a_role(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()
        self.mock_sts.assume_role.assert_not_called()

    def test_auto_mode_is_not_implemented_but_still_no_mutation(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "auto"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "auto"})
        self.mock_sts.assume_role.assert_not_called()
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})

    def test_default_mode_is_detect_when_env_var_unset(self) -> None:
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("REMEDIATION_MODE", None)
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result["mode"], "detect")


class ContainModeTests(SpokeAssumeRoleMixin, unittest.TestCase):
    """contain mode: cross-account assume-role + SSM invocation, per
    docs/plan-phase3.md §3-4.
    """

    @staticmethod
    def _env(**overrides: str) -> dict[str, str]:
        env = {"REMEDIATION_MODE": "contain"}
        env.update(overrides)
        return env

    def test_success_assumes_spoke_role_and_invokes_ssm_with_s3_parameters(self) -> None:
        finding = _finding(
            "S3.8", finding_id="f1", resource_arn="arn:aws:s3:::my-bucket", account_id="999988887777"
        )
        with patch.dict(os.environ, self._env(ENVIRONMENT="dev")):
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_sts.assume_role.assert_called_once_with(
            RoleArn="arn:aws:iam::999988887777:role/icekill-dev-spoke-remediation",
            RoleSessionName="icekill-orchestrator",
        )
        self.mock_spoke_ssm.start_automation_execution.assert_called_once_with(
            DocumentName="icekill-dev-remediate-s3-8",
            Parameters={"BucketName": ["my-bucket"]},
        )
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})

    def test_uses_the_findings_region_not_the_lambdas(self) -> None:
        finding = _finding("S3.8")
        finding["Region"] = "eu-west-1"
        with patch.dict(os.environ, self._env()):
            handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(self.mock_session_cls.call_args.kwargs["region_name"], "eu-west-1")

    def test_falls_back_to_the_resource_region(self) -> None:
        finding = _finding("S3.8")
        finding["Resources"][0]["Region"] = "eu-west-3"
        with patch.dict(os.environ, self._env()):
            handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(self.mock_session_cls.call_args.kwargs["region_name"], "eu-west-3")

    def test_success_invokes_ssm_with_ec2_parameters(self) -> None:
        finding = _finding(
            "EC2.2",
            finding_id="f2",
            resource_arn="arn:aws:ec2:us-east-1:123456789012:security-group/sg-0abc123",
        )
        with patch.dict(os.environ, self._env(ENVIRONMENT="dev")):
            handler.lambda_handler(_event(finding), context=None)

        self.mock_spoke_ssm.start_automation_execution.assert_called_once_with(
            DocumentName="icekill-dev-remediate-ec2-2",
            Parameters={"GroupId": ["sg-0abc123"]},
        )

    def test_role_arn_and_document_name_use_the_environment_env_var(self) -> None:
        finding = _finding("S3.8", finding_id="f3", account_id="555566667777")
        with patch.dict(os.environ, self._env(ENVIRONMENT="prod")):
            handler.lambda_handler(_event(finding), context=None)

        self.mock_sts.assume_role.assert_called_once_with(
            RoleArn="arn:aws:iam::555566667777:role/icekill-prod-spoke-remediation",
            RoleSessionName="icekill-orchestrator",
        )
        self.mock_spoke_ssm.start_automation_execution.assert_called_once_with(
            DocumentName="icekill-prod-remediate-s3-8",
            Parameters={"BucketName": ["example-bucket-f3"]},
        )

    def test_assume_role_failure_leaves_finding_new(self) -> None:
        self.mock_sts.assume_role.side_effect = RuntimeError("access denied")
        finding = _finding("S3.8", finding_id="f4")
        with patch.dict(os.environ, self._env()):
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_spoke_ssm.start_automation_execution.assert_not_called()
        self.mock_securityhub.batch_update_findings.assert_not_called()

    def test_ssm_failure_leaves_finding_new(self) -> None:
        self.mock_spoke_ssm.start_automation_execution.side_effect = RuntimeError("boom")
        finding = _finding("S3.8", finding_id="f5")
        with patch.dict(os.environ, self._env()):
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_securityhub.batch_update_findings.assert_not_called()

    def test_mixed_success_and_failure_only_updates_the_successful_one(self) -> None:
        ok_finding = _finding("S3.8", finding_id="ok", resource_arn="arn:aws:s3:::ok-bucket")
        failing_finding = _finding("EC2.2", finding_id="failing")

        # Both findings assume their spoke role fine (default mock from
        # setUp); only the second one's SSM call fails.
        self.mock_spoke_ssm.start_automation_execution.side_effect = [
            {"AutomationExecutionId": "exec-ok"},
            RuntimeError("boom"),
        ]

        with patch.dict(os.environ, self._env()):
            result = handler.lambda_handler(_event(ok_finding, failing_finding), context=None)

        self.assertEqual(result["processed"], 2)
        self.mock_securityhub.batch_update_findings.assert_called_once()
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(
            kwargs["FindingIdentifiers"],
            [{"Id": "ok", "ProductArn": ok_finding["ProductArn"]}],
        )


class WorkflowStatusTests(SpokeAssumeRoleMixin, unittest.TestCase):
    """Asserts each mode sets the workflow status CLAUDE.md documents for it."""

    def test_detect_mode_sets_notified(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(_finding("S3.8")), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})

    def test_contain_mode_never_claims_resolved(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "contain"}):
            handler.lambda_handler(_event(_finding("S3.8")), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})
        self.assertEqual(kwargs["Note"]["UpdatedBy"], handler.NOTE_AUTHOR_CONTAIN)

    def test_finding_identifiers_use_id_and_product_arn(self) -> None:
        finding = _finding("EC2.2", finding_id="finding-42")
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(finding), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(
            kwargs["FindingIdentifiers"],
            [{"Id": "finding-42", "ProductArn": finding["ProductArn"]}],
        )

    def test_groups_findings_by_product_arn(self) -> None:
        finding_a = _finding("S3.8", finding_id="a")
        finding_b = _finding("EC2.2", finding_id="b")
        finding_b["ProductArn"] = "arn:aws:securityhub:us-east-1::product/other/other"

        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(finding_a, finding_b), context=None)

        self.assertEqual(self.mock_securityhub.batch_update_findings.call_count, 2)

    def test_no_findings_means_no_api_call(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(), context=None)

        self.assertEqual(result, {"processed": 0, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_not_called()


class ContainEligibilityTests(SpokeAssumeRoleMixin, unittest.TestCase):
    """Which NOTIFIED findings contain mode picks up, and which it must
    skip. Getting this wrong either hides findings or loops forever.
    """

    def _starts(self, author: str | None, updated_at: str | None = None, status: str = "NOTIFIED") -> bool:
        finding = _finding("S3.8")
        finding["Workflow"]["Status"] = status
        if author is not None:
            finding["Note"] = {"Text": "x", "UpdatedBy": author}
            if updated_at is not None:
                finding["Note"]["UpdatedAt"] = updated_at
        with patch.dict(os.environ, {"REMEDIATION_MODE": "contain"}):
            handler.lambda_handler(_event(finding), context=None)
        started = self.mock_spoke_ssm.start_automation_execution.called
        self.assertEqual(self.mock_securityhub.batch_update_findings.called, started)
        return started

    @staticmethod
    def _ago(**delta: int) -> str:
        moment = datetime.now(timezone.utc) - timedelta(**delta)
        return moment.strftime("%Y-%m-%dT%H:%M:%S.000Z")

    def test_finding_logged_in_detect_mode_is_picked_up(self) -> None:
        self.assertTrue(self._starts(handler.NOTE_AUTHOR_LOGGED, self._ago(seconds=5)))

    def test_own_status_update_does_not_retrigger(self) -> None:
        self.assertFalse(self._starts(handler.NOTE_AUTHOR_CONTAIN, self._ago(seconds=5)))

    def test_still_failing_after_the_window_is_retried(self) -> None:
        self.assertTrue(self._starts(handler.NOTE_AUTHOR_CONTAIN, self._ago(hours=2)))

    def test_unreadable_timestamp_is_skipped(self) -> None:
        self.assertFalse(self._starts(handler.NOTE_AUTHOR_CONTAIN, "not-a-date"))

    def test_missing_timestamp_is_skipped(self) -> None:
        self.assertFalse(self._starts(handler.NOTE_AUTHOR_CONTAIN))

    def test_notified_by_a_person_is_left_alone(self) -> None:
        self.assertFalse(self._starts("alice", self._ago(hours=48)))

    def test_notified_without_a_note_is_left_alone(self) -> None:
        self.assertFalse(self._starts(None))

    def test_suppressed_is_left_alone(self) -> None:
        self.assertFalse(self._starts(handler.NOTE_AUTHOR_LOGGED, status="SUPPRESSED"))


class MalformedFindingTests(SpokeAssumeRoleMixin, unittest.TestCase):
    """A malformed finding logs an error and does not block the rest of the batch."""

    def test_finding_missing_required_field_is_skipped_not_fatal(self) -> None:
        broken = {"Id": "broken-finding"}  # missing Compliance, Resources, ProductArn, AwsAccountId
        good = _finding("S3.8", finding_id="good-finding")

        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(broken, good), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()


if __name__ == "__main__":
    unittest.main()
